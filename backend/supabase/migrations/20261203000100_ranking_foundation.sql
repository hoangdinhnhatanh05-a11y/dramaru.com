-- Nền dữ liệu cho xếp hạng chung (xem docs/recommendations.md, mục «Danh sách chung»).
--
-- 1. Đếm người xem khác nhau theo ngày, không đếm thô từng tập: một người xem dồn 80 tập chỉ là
--    1 người xem của phim đó trong ngày. Khách (tài khoản chưa xác nhận email) cũng được đếm:
--    episode_views vẫn chỉ dành cho tài khoản (trigger ACCOUNT_REQUIRED của 20261103000100), nên khách
--    chống đếm trùng bằng guest_plays, bảng chỉ giữ dấu theo ngày và tự xóa sau 2 ngày.
--    Lượt của khách nặng guest_weight (mặc định 0.5): tạo hàng loạt tài khoản khách là cách rẻ nhất
--    để đẩy «Популярные».
-- 2. dramas.published_at: lúc phim được đăng lần đầu. «Новинки» xếp theo cột này thay cho created_at.
-- 3. Thẻ từ media-sync đi qua cùng bước chuẩn hóa với admin.
-- 4. drama_rank_stats: bảng điểm xếp hạng chung (trend, top), tính lại tối đa mỗi 10 phút.

-- ------------------------------------------------------------------ 1. người xem theo ngày
alter table public.drama_daily_plays
  add column viewers int not null default 0 check (viewers >= 0),
  add column weighted_viewers real not null default 0 check (weighted_viewers >= 0);
-- Ngày cũ chưa đếm người xem: lấy số lượt làm giá trị gần đúng (đã dedup theo user/tập/ngày).
update public.drama_daily_plays set viewers = least(plays, 2147483647), weighted_viewers = plays;

-- Dấu «khách đã được đếm tập này hôm nay»; không phải lịch sử xem.
create table public.guest_plays (
  user_id uuid not null references auth.users(id) on delete cascade,
  episode_id uuid not null references public.episodes(id) on delete cascade,
  drama_id uuid not null references public.dramas(id) on delete cascade,
  day date not null,
  primary key (user_id, day, episode_id)
);
create index guest_plays_day_idx on public.guest_plays(day);
alter table public.guest_plays enable row level security;
revoke all on public.guest_plays from public, anon, authenticated;

-- Trọng số xếp hạng chung; đọc qua _rank_weights(), khóa thiếu/sai kiểu dùng mặc định.
create function public._rank_weights() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(d.key, case when jsonb_typeof(s.v->d.key) = 'number'
      then to_jsonb(least(greatest((s.v->>d.key)::numeric, d.lo), d.hi)) else d.value end)
  from (values
    ('guest_weight', '0.5'::jsonb, 0::numeric, 1::numeric),
    ('trend_half_life_days', '3'::jsonb, 0.5, 30),
    ('top_min_seconds', '30'::jsonb, 0, 600),
    ('top_episodes', '3'::jsonb, 1, 20),
    ('top_window_days', '90'::jsonb, 7, 365)
  ) d(key, value, lo, hi)
  cross join (select coalesce(public._setting('rank_weights'), '{}'::jsonb) v) s
$$;
insert into public.app_settings(key, value, description) values
  ('rank_weights', public._rank_weights(), 'Tham số danh sách chung (trending/top); xem docs/recommendations.md')
  on conflict do nothing;

create or replace function public.record_play(p_episode_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_drama uuid;
  v_day date := (now() at time zone 'UTC')::date;
  v_first boolean;
  v_guest boolean;
begin
  select e.drama_id into v_drama from public.episodes e join public.dramas d on d.id = e.drama_id
    where e.id = p_episode_id and d.is_published;
  if not found then return; end if;
  v_guest := not public._is_registered_user(v_uid);
  -- Cùng khóa theo user: chống vượt 300 khi nhiều request chạy đồng thời.
  perform pg_advisory_xact_lock(hashtextextended('reco-play:' || v_uid::text, 0));
  if v_guest then
    delete from public.guest_plays where user_id = v_uid and day < v_day;
    if (select count(*) from public.guest_plays where user_id = v_uid and day = v_day) >= 300 then return; end if;
    v_first := not exists(select 1 from public.guest_plays where user_id = v_uid and day = v_day and drama_id = v_drama);
    insert into public.guest_plays(user_id, episode_id, drama_id, day) values(v_uid, p_episode_id, v_drama, v_day)
      on conflict do nothing;
    if not found then return; end if;
  else
    if (select count(*) from public.episode_views where user_id = v_uid and last_play_counted_on = v_day) >= 300 then return; end if;
    -- Tập khác của cùng phim đã được đếm hôm nay thì người này đã là người xem của phim hôm nay.
    v_first := not exists(select 1 from public.episode_views
      where user_id = v_uid and drama_id = v_drama and episode_id <> p_episode_id and last_play_counted_on = v_day);
    insert into public.episode_views(user_id, episode_id, drama_id, last_play_counted_on)
      values(v_uid, p_episode_id, v_drama, v_day)
      on conflict(user_id, episode_id) do update set last_play_counted_on = excluded.last_play_counted_on
      where public.episode_views.last_play_counted_on is distinct from excluded.last_play_counted_on;
    if not found then return; end if;
  end if;
  update public.episodes set play_count = play_count + 1 where id = p_episode_id;
  update public.dramas set play_count = play_count + 1 where id = v_drama;
  insert into public.drama_daily_plays(drama_id, day, plays, viewers, weighted_viewers)
    values(v_drama, v_day, 1, v_first::int, case when not v_first then 0
      when v_guest then (public._rank_weights()->>'guest_weight')::real else 1 end)
    on conflict(drama_id, day) do update set plays = public.drama_daily_plays.plays + 1,
      viewers = public.drama_daily_plays.viewers + excluded.viewers,
      weighted_viewers = public.drama_daily_plays.weighted_viewers + excluded.weighted_viewers;
end $$;
revoke all on function public.record_play(uuid) from public, anon;
grant execute on function public.record_play(uuid) to authenticated;

-- ------------------------------------------------------------------ 2. ngày đăng
alter table public.dramas add column published_at timestamptz;
update public.dramas set published_at = created_at where is_published;
create index dramas_published_at_idx on public.dramas(published_at desc) where is_published;

-- Ghi lần đăng đầu tiên; ẩn rồi đăng lại không làm phim thành «mới».
-- Phim nhập kèm ngày phát hành (created_at trong quá khứ) giữ ngày đó.
create function public._dramas_published_at() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.is_published and new.published_at is null then
    new.published_at := case when tg_op = 'INSERT' then least(coalesce(new.created_at, now()), now()) else now() end;
  end if;
  return new;
end $$;
revoke all on function public._dramas_published_at() from public, anon, authenticated;
create trigger dramas_published_at before insert or update of is_published on public.dramas
  for each row execute function public._dramas_published_at();

-- Nhãn «Новинка» theo ngày đăng (giữ nguyên mọi trường khác của bản 20261024001000).
create or replace function public._drama_meta(d public.dramas) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'drama_id', d.id,
    'drama_title', d.title,
    'drama_description', d.description,
    'drama_play_times', d.play_count,
    'drama_cover_url', d.cover_url,
    'new_release', coalesce(d.published_at, d.created_at) > now() - interval '14 days',
    'drama_length', (select count(*) from public.episodes e where e.drama_id = d.id),
    'drama_video_orientation', d.orientation,
    'free_episodes', d.free_episodes,
    'episode_price', d.episode_price,
    'tags', d.tags,
    'season_group', d.season_group,
    'season_number', d.season_number,
    'age_rating', d.age_rating
  )
$$;
revoke execute on function public._drama_meta(public.dramas) from public, anon, authenticated;

-- ------------------------------------------------------------------ 3. thẻ từ media-sync
create or replace function public.media_sync_upsert(p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_drama uuid;
  v_episode uuid;
  ep jsonb := p->'episode';
  v_tags text[] := public._normalize_drama_tags(
    coalesce(array(select jsonb_array_elements_text(coalesce(p->'tags', '[]'::jsonb))), '{}'));
begin
  if coalesce(p->>'source_key', '') = '' or coalesce(p->>'title', '') = '' or ep is null then
    raise exception 'MEDIA_SYNC_BAD_PAYLOAD';
  end if;

  select id into v_drama from public.dramas where source_key = p->>'source_key' for update;
  if v_drama is null then
    insert into public.dramas (title, cover_url, tags, is_published, source_key)
    values (p->>'title', nullif(p->>'poster_url', ''), v_tags,
            coalesce((p->>'publish')::boolean, true), p->>'source_key')
    returning id into v_drama;
  else
    update public.dramas set
      title = case when coalesce((p->>'title_final')::boolean, false) then p->>'title' else title end,
      cover_url = coalesce(cover_url, nullif(p->>'poster_url', '')),
      tags = case when cardinality(tags) = 0 then v_tags else tags end
    where id = v_drama;
  end if;

  insert into public.episodes (drama_id, episode_number, video_path, duration_seconds, width, height, cover_url)
  values (v_drama, (ep->>'number')::int,
          (ep->>'base_path') || '/' || (ep->'video'->>'file'),
          (ep->>'duration')::numeric, (ep->>'width')::int, (ep->>'height')::int,
          nullif(ep->>'cover_url', ''))
  on conflict (drama_id, episode_number) do update set
    video_path = excluded.video_path,
    duration_seconds = excluded.duration_seconds,
    width = excluded.width,
    height = excluded.height,
    cover_url = coalesce(public.episodes.cover_url, excluded.cover_url)
  returning id into v_episode;

  insert into public.episode_media (episode_id, base_path, video, tracks, source_fingerprint, updated_at)
  values (v_episode, ep->>'base_path', ep->'video', ep->'tracks', ep->>'fingerprint', now())
  on conflict (episode_id) do update set
    base_path = excluded.base_path,
    video = excluded.video,
    tracks = excluded.tracks,
    source_fingerprint = excluded.source_fingerprint,
    updated_at = now();

  return v_episode;
end;
$$;
revoke execute on function public.media_sync_upsert(jsonb) from public, anon, authenticated;
grant execute on function public.media_sync_upsert(jsonb) to service_role;

create or replace function public.media_sync_drama(p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_drama uuid;
  v_prev public.drama_source_meta;
  v_status text := nullif(p->>'status', '');
  v_tags text[] := public._normalize_drama_tags(
    array(select jsonb_array_elements_text(coalesce(p->'tags', '[]'::jsonb))));
begin
  if coalesce(p->>'source_key', '') = '' or coalesce(p->>'etag', '') = '' then
    raise exception 'MEDIA_SYNC_BAD_PAYLOAD';
  end if;

  select id into v_drama from public.dramas where source_key = p->>'source_key' for update;
  if v_drama is null then
    return null;
  end if;
  select * into v_prev from public.drama_source_meta where drama_id = v_drama;

  update public.dramas set
    title = coalesce(nullif(btrim(p->>'title'), ''), title),
    description = coalesce(nullif(btrim(p->>'description'), ''), description),
    tags = case when cardinality(v_tags) > 0 then v_tags else tags end,
    cover_url = coalesce(nullif(p->>'poster_url', ''), cover_url)
  where id = v_drama;

  insert into public.drama_source_meta (drama_id, etag, cover_src, status, meta, updated_at)
  values (v_drama, p->>'etag',
          coalesce(nullif(p->>'cover_src', ''), v_prev.cover_src),
          coalesce(v_status, v_prev.status),
          coalesce(p->'meta', '{}'::jsonb), now())
  on conflict (drama_id) do update set
    etag = excluded.etag,
    cover_src = excluded.cover_src,
    status = excluded.status,
    meta = excluded.meta,
    updated_at = now();

  return v_drama;
end;
$$;
revoke execute on function public.media_sync_drama(jsonb) from public, anon, authenticated;
grant execute on function public.media_sync_drama(jsonb) to service_role;

update public.dramas set tags = public._normalize_drama_tags(tags)
  where tags is distinct from public._normalize_drama_tags(tags);

-- ------------------------------------------------------------------ 4. điểm xếp hạng chung
-- trend: người xem theo ngày giảm nửa sau mỗi trend_half_life_days (ý tưởng «hot» của Reddit /
--   Hacker News: lượt xem gần đây nặng hơn), cửa sổ 28 ngày.
-- top: cận dưới Wilson 80% (Reddit _sorts.pyx, z = 1.2816) của tỷ lệ người đã xem thật
--   (tập 1 ≥ top_min_seconds hoặc hoàn tất một tập) rồi xem tiếp hết top_episodes tập hoặc hết phim.
--   Phim 3/3 người xem tiếp không vượt phim 900/1000; phim chưa ai xem có top = 0.
create table public.drama_rank_stats (
  drama_id uuid primary key references public.dramas(id) on delete cascade,
  trend double precision not null default 0,
  viewers int not null default 0,
  retained int not null default 0,
  top double precision not null default 0
);
create table public.drama_rank_state (
  id boolean primary key default true check (id),
  refreshed_at timestamptz not null default '-infinity'
);
insert into public.drama_rank_state default values;
alter table public.drama_rank_stats enable row level security;
alter table public.drama_rank_state enable row level security;
revoke all on public.drama_rank_stats, public.drama_rank_state from public, anon, authenticated;

create function public.refresh_drama_rank_stats() returns void
language plpgsql security definer set search_path = '' as $$
declare
  w jsonb := public._rank_weights();
  v_today date := (now() at time zone 'UTC')::date;
  v_half float8 := (w->>'trend_half_life_days')::float8;
  v_min numeric := (w->>'top_min_seconds')::numeric;
  v_eps int := round((w->>'top_episodes')::numeric)::int;
  v_since timestamptz := now() - make_interval(days => round((w->>'top_window_days')::numeric)::int);
  z float8 := 1.2816;
begin
  -- dấu chống đếm trùng của khách chỉ cần cho hôm nay
  delete from public.guest_plays where day < v_today - 1;
  delete from public.drama_rank_stats;
  insert into public.drama_rank_stats(drama_id, trend, viewers, retained, top)
  with trend as (
    select p.drama_id, sum(p.weighted_viewers * power(0.5, (v_today - p.day) / v_half))::float8 trend
    from public.drama_daily_plays p
    where p.day > v_today - 28
    group by p.drama_id
  ), lengths as (
    select e.drama_id, count(*)::int n from public.episodes e group by e.drama_id
  ), per_user as (
    select v.drama_id, v.user_id,
      bool_or(v.completed or (e.episode_number = 1 and v.max_position_seconds >= v_min)) started,
      count(*) filter (where v.completed) completed
    from public.episode_views v join public.episodes e on e.id = v.episode_id
    where v.last_at >= v_since
    group by v.drama_id, v.user_id
  ), retention as (
    select u.drama_id, count(*)::int viewers,
      count(*) filter (where u.completed >= least(v_eps, l.n))::int retained
    from per_user u join lengths l using (drama_id)
    where u.started
    group by u.drama_id
  )
  select d.id, coalesce(t.trend, 0), coalesce(r.viewers, 0), coalesce(r.retained, 0),
    case when coalesce(r.viewers, 0) = 0 then 0 else
      (r.retained::float8 / r.viewers + z*z / (2*r.viewers)
        - z * sqrt((r.retained::float8 / r.viewers) * (1 - r.retained::float8 / r.viewers) / r.viewers
                   + z*z / (4.0*r.viewers*r.viewers)))
      / (1 + z*z / r.viewers) end
  from public.dramas d left join trend t on t.drama_id = d.id left join retention r on r.drama_id = d.id;
  update public.drama_rank_state set refreshed_at = now();
end $$;

-- Gọi đầu mỗi RPC danh sách: chỉ một request tính lại, các request khác đọc bản cũ.
create function public._ensure_drama_rank_stats() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select refreshed_at from public.drama_rank_state) > now() - interval '10 minutes' then return; end if;
  if not pg_try_advisory_xact_lock(hashtextextended('drama-rank-stats', 0)) then return; end if;
  if (select refreshed_at from public.drama_rank_state) > now() - interval '10 minutes' then return; end if;
  perform public.refresh_drama_rank_stats();
end $$;

-- IDF của thẻ (TF-IDF): thẻ hiếm nặng hơn thẻ gần như phim nào cũng có.
create function public._tag_idf() returns table(tag text, idf double precision)
language sql stable security definer set search_path = '' as $$
  -- +0.1: thẻ có ở mọi phim vẫn còn chút trọng số thay vì 0.
  select lower(btrim(x)) tag,
    ln((select count(*) from public.dramas where is_published)::float8 / count(distinct d.id)) + 0.1
  from public.dramas d cross join unnest(d.tags) x
  where d.is_published and btrim(x) <> ''
  group by 1
$$;

revoke all on function public._rank_weights(), public.refresh_drama_rank_stats(), public._ensure_drama_rank_stats(),
  public._tag_idf() from public, anon, authenticated;
grant execute on function public.refresh_drama_rank_stats() to service_role;

select public.refresh_drama_rank_stats();
