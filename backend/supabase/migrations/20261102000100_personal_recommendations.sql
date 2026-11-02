-- Gợi ý bằng công thức trong Postgres; không dùng ML, không ghi từng sự kiện feed.
create table public.episode_views (
  user_id uuid not null references auth.users(id) on delete cascade,
  episode_id uuid not null references public.episodes(id) on delete cascade,
  drama_id uuid not null references public.dramas(id) on delete cascade,
  max_position_seconds numeric not null default 0 check (max_position_seconds between 0 and 86400),
  completed boolean not null default false,
  first_at timestamptz not null default now(),
  last_at timestamptz not null default now(),
  last_play_counted_on date,
  primary key(user_id, episode_id)
);
create index episode_views_drama_idx on public.episode_views(user_id, drama_id);
create index episode_views_daily_idx on public.episode_views(user_id, last_play_counted_on);
create table public.feed_signals (
  user_id uuid not null references auth.users(id) on delete cascade,
  drama_id uuid not null references public.dramas(id) on delete cascade,
  shown_count int not null default 0 check (shown_count >= 0),
  last_shown_at timestamptz,
  skip_count int not null default 0 check (skip_count >= 0),
  last_skip_at timestamptz,
  -- Hai mốc gần nhất đủ kiểm tra >= 2 skip trong cửa sổ trượt 14 ngày.
  previous_skip_at timestamptz,
  open_count int not null default 0 check (open_count >= 0),
  last_open_at timestamptz,
  primary key(user_id, drama_id)
);
create table public.user_genre_prefs (
  user_id uuid not null references auth.users(id) on delete cascade,
  tag text not null check (char_length(tag) between 1 and 40),
  created_at timestamptz not null default now(),
  primary key(user_id, tag)
);
create table public.drama_daily_plays (
  drama_id uuid not null references public.dramas(id) on delete cascade,
  day date not null,
  plays bigint not null default 0 check (plays >= 0),
  primary key(drama_id, day)
);
create index drama_daily_plays_day_idx on public.drama_daily_plays(day, drama_id);
alter table public.episode_views enable row level security;
alter table public.feed_signals enable row level security;
alter table public.user_genre_prefs enable row level security;
alter table public.drama_daily_plays enable row level security;
create policy own_views on public.episode_views for select to authenticated using (user_id = (select auth.uid()));
create policy own_signals on public.feed_signals for select to authenticated using (user_id = (select auth.uid()));
create policy own_genres on public.user_genre_prefs for select to authenticated using (user_id = (select auth.uid()));
-- Thống kê tổng hợp không có user: chỉ hàm nội bộ được đọc.
revoke all on public.episode_views, public.feed_signals, public.user_genre_prefs, public.drama_daily_plays from public, anon, authenticated;
grant select on public.episode_views, public.feed_signals, public.user_genre_prefs to authenticated;
-- Ghi cả khi bỏ qua làm quen, để chỉ hỏi một lần trên mọi thiết bị của tài khoản.
alter table public.profiles add column reco_onboarded_at timestamptz;

alter table public.consents drop constraint consents_consent_type_check;
alter table public.consents add constraint consents_consent_type_check
  check (consent_type in ('pd_processing','terms','marketing','cookies','recommendations'));
create index consents_latest_type_idx on public.consents(user_id, consent_type, created_at desc, id desc);
create function public._reco_enabled(uid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select granted from public.consents where user_id = uid and consent_type = 'recommendations'
    order by created_at desc, id desc limit 1), true)
$$;

create or replace function public.save_progress(p_drama_id uuid, p_episode_number int, p_position_seconds int)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_e public.episodes;
  v_pos numeric;
begin
  if not exists(select 1 from auth.users where id = v_uid) then return; end if;
  select e.* into v_e from public.episodes e join public.dramas d on d.id = e.drama_id
    where d.id = p_drama_id and d.is_published and e.episode_number = p_episode_number;
  if not found then return; end if;
  v_pos := least(greatest(coalesce(p_position_seconds, 0), 0), 86400,
    coalesce(nullif(greatest(v_e.duration_seconds, 0), 0), 86400));
  insert into public.watch_history(user_id, drama_id, episode_number, position_seconds, updated_at)
    values(v_uid, p_drama_id, p_episode_number, floor(v_pos)::int, now())
    on conflict(user_id, drama_id) do update set episode_number = excluded.episode_number,
      position_seconds = excluded.position_seconds, updated_at = excluded.updated_at;
  insert into public.episode_views(user_id, episode_id, drama_id, max_position_seconds, completed)
    values(v_uid, v_e.id, p_drama_id, v_pos,
      coalesce(v_e.duration_seconds > 0 and (v_pos >= v_e.duration_seconds * .9 or v_pos >= v_e.duration_seconds - 5), false))
    on conflict(user_id, episode_id) do update set
      max_position_seconds = least(greatest(public.episode_views.max_position_seconds, excluded.max_position_seconds),
        86400, coalesce(nullif(greatest(v_e.duration_seconds, 0), 0), 86400)),
      completed = public.episode_views.completed or excluded.completed, last_at = now();
end $$;

create or replace function public.record_play(p_episode_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_drama uuid;
  v_day date := (now() at time zone 'UTC')::date;
begin
  select e.drama_id into v_drama from public.episodes e join public.dramas d on d.id = e.drama_id
    where e.id = p_episode_id and d.is_published;
  if not found then return; end if;
  -- Cùng khóa theo user: chống vượt 300 khi nhiều request chạy đồng thời.
  perform pg_advisory_xact_lock(hashtextextended('reco-play:' || v_uid::text, 0));
  if (select count(*) from public.episode_views where user_id = v_uid and last_play_counted_on = v_day) >= 300 then return; end if;
  insert into public.episode_views(user_id, episode_id, drama_id, last_play_counted_on)
    values(v_uid, p_episode_id, v_drama, v_day)
    on conflict(user_id, episode_id) do update set last_play_counted_on = excluded.last_play_counted_on
    where public.episode_views.last_play_counted_on is distinct from excluded.last_play_counted_on;
  if not found then return; end if;
  update public.episodes set play_count = play_count + 1 where id = p_episode_id;
  update public.dramas set play_count = play_count + 1 where id = v_drama;
  insert into public.drama_daily_plays(drama_id, day, plays) values(v_drama, v_day, 1)
    on conflict(drama_id, day) do update set plays = public.drama_daily_plays.plays + 1;
end $$;

create function public.record_feed_signals(p_events jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_event jsonb;
  v_id uuid;
  v_kind text;
begin
  -- Cùng khóa với rút đồng ý và chọn thể loại: không thể ghi lại sau khi đã xóa.
  perform pg_advisory_xact_lock(hashtextextended('consents:' || v_uid::text, 0));
  if not public._reco_enabled(v_uid) or jsonb_typeof(p_events) is distinct from 'array' then return; end if;
  for v_event in select value from jsonb_array_elements(p_events) limit 50 loop
    v_kind := v_event->>'kind';
    if v_kind is null or v_kind not in ('shown','skip','open') then continue; end if;
    begin v_id := (v_event->>'drama_id')::uuid;
    exception when invalid_text_representation then continue; end;
    if not exists(select 1 from public.dramas where id = v_id and is_published) then continue; end if;
    insert into public.feed_signals(user_id, drama_id, shown_count, last_shown_at, skip_count, last_skip_at, open_count, last_open_at)
      values(v_uid, v_id, (v_kind='shown')::int, case when v_kind='shown' then now() end,
        (v_kind='skip')::int, case when v_kind='skip' then now() end,
        (v_kind='open')::int, case when v_kind='open' then now() end)
      on conflict(user_id, drama_id) do update set
        shown_count = least(public.feed_signals.shown_count::bigint + excluded.shown_count, 2147483647),
        last_shown_at = coalesce(excluded.last_shown_at, public.feed_signals.last_shown_at),
        skip_count = least(public.feed_signals.skip_count::bigint + excluded.skip_count, 2147483647),
        previous_skip_at = case when v_kind='skip' then public.feed_signals.last_skip_at else public.feed_signals.previous_skip_at end,
        last_skip_at = coalesce(excluded.last_skip_at, public.feed_signals.last_skip_at),
        open_count = least(public.feed_signals.open_count::bigint + excluded.open_count, 2147483647),
        last_open_at = coalesce(excluded.last_open_at, public.feed_signals.last_open_at);
  end loop;
end $$;

create function public.set_genre_prefs(p_tags text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare v_uid uuid := public._require_user();
begin
  perform pg_advisory_xact_lock(hashtextextended('consents:' || v_uid::text, 0));
  update public.profiles set reco_onboarded_at = coalesce(reco_onboarded_at, now()) where id = v_uid;
  if not public._reco_enabled(v_uid) then return; end if;
  if cardinality(p_tags) > 5 then raise exception 'TOO_MANY_TAGS'; end if;
  if exists(select 1 from unnest(p_tags) t where char_length(t) > 40) then raise exception 'TAG_TOO_LONG'; end if;
  delete from public.user_genre_prefs where user_id = v_uid;
  insert into public.user_genre_prefs(user_id, tag)
    select distinct v_uid, lower(btrim(t)) from unnest(p_tags) t
    where btrim(t) <> '' and exists(select 1 from public.dramas d, unnest(d.tags) dt
      where d.is_published and lower(btrim(dt)) = lower(btrim(t)));
end $$;
create function public.get_genre_prefs() returns json
language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public._require_user();
begin
  return json_build_object('tags', coalesce((select json_agg(tag order by tag) from public.user_genre_prefs where user_id = v_uid), '[]'::json),
    'onboarded', (select reco_onboarded_at is not null from public.profiles where id = v_uid),
    'enabled', public._reco_enabled(v_uid));
end $$;

-- Chuẩn hóa giữ cách viết và vị trí xuất hiện đầu tiên (tag đầu là tag chính).
create function public._normalize_drama_tags(p_tags text[]) returns text[]
language sql immutable security definer set search_path = '' as $$
  select coalesce(array_agg(tag order by ord), '{}'::text[]) from (
    select distinct on (lower(tag)) tag, ord from (
      select regexp_replace(btrim(t), '[[:space:]]+', ' ', 'g') tag, ord
      from unnest(p_tags) with ordinality u(t, ord)) n
    where tag <> '' order by lower(tag), ord) dedup
$$;
update public.dramas set tags = public._normalize_drama_tags(tags);

create or replace function public.record_consent(
  p_type text, p_version text, p_source text, p_granted boolean default true)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_headers json := nullif(current_setting('request.headers', true), '')::json;
  v_granted boolean := coalesce(p_granted, true);
  v_last public.consents;
  v_row public.consents;
begin
  if p_type is null or p_type not in ('pd_processing', 'terms', 'marketing', 'cookies', 'recommendations') then
    raise exception 'BAD_CONSENT_TYPE';
  end if;
  if p_source is null or p_source not in ('web', 'ios', 'android') then
    raise exception 'BAD_SOURCE';
  end if;
  if p_version is null or p_version !~ '^[A-Za-z0-9._-]{1,64}$' then
    raise exception 'BAD_VERSION';
  end if;

  -- khóa theo user để hai lần gọi cùng lúc không cùng lọt qua bước đếm / kiểm tra
  perform pg_advisory_xact_lock(hashtextextended('consents:' || v_uid::text, 0));
  if p_type = 'recommendations' and not v_granted then
    delete from public.feed_signals where user_id = v_uid;
    delete from public.user_genre_prefs where user_id = v_uid;
  end if;
  if v_granted then
    if (select count(*) from public.consents
         where user_id = v_uid and granted
           and created_at > now() - interval '1 hour') >= 20 then
      raise exception 'TOO_MANY_REQUESTS';
    end if;
  else
    select * into v_last from public.consents
     where user_id = v_uid and consent_type = p_type
     order by created_at desc, id desc
     limit 1;
    if found and not v_last.granted then
      return json_build_object('id', v_last.id, 'created_at', v_last.created_at);
    end if;
  end if;

  insert into public.consents (user_id, consent_type, document_version, granted, source, ip, user_agent)
  values (v_uid, p_type, p_version, v_granted, p_source,
          public._request_ip(), left(v_headers ->> 'user-agent', 500))
  returning * into v_row;

  return json_build_object('id', v_row.id, 'created_at', v_row.created_at);
end;
$$;

revoke execute on function public.record_consent(text, text, text, boolean) from public, anon;
grant execute on function public.record_consent(text, text, text, boolean) to authenticated;

create or replace function public.admin_upsert_drama(
  p_id           uuid default null,
  p_title        text default null,
  p_description  text default '',
  p_cover_url    text default null,
  p_orientation  smallint default 0,
  p_free_episodes int default 5,
  p_episode_price int default 10,
  p_tags         text[] default '{}',
  p_sections     text[] default '{}',
  p_is_published boolean default true,
  p_sort_order   int default 0
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_title is null or btrim(p_title) = '' then
    raise exception 'TITLE_REQUIRED' using errcode = '22023';
  end if;

  p_tags := public._normalize_drama_tags(p_tags);
  if p_id is null then
    insert into public.dramas (title, description, cover_url, orientation, free_episodes,
                               episode_price, tags, sections, is_published, sort_order)
    values (btrim(p_title), coalesce(p_description, ''), p_cover_url, p_orientation,
            p_free_episodes, p_episode_price, p_tags, p_sections, p_is_published, p_sort_order)
    returning id into v_id;
  else
    update public.dramas set
      title = btrim(p_title), description = coalesce(p_description, ''), cover_url = p_cover_url,
      orientation = p_orientation, free_episodes = p_free_episodes, episode_price = p_episode_price,
      tags = p_tags, sections = p_sections, is_published = p_is_published, sort_order = p_sort_order
    where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'DRAMA_NOT_FOUND' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end;
$$;


-- Trọng số hợp lệ 0..10; khóa thiếu/sai kiểu dùng mặc định trong code.
create function public._reco_weights() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(d.key, case when jsonb_typeof(s.v->d.key) = 'number'
      then to_jsonb(least(greatest((s.v->>d.key)::numeric, 0), 10)) else d.value end)
  from jsonb_each('{"affinity":0.50,"hot7d":0.25,"freshness":0.15,"random":0.10,
    "general_hot7d":0.60,"general_freshness":0.25,"general_editorial":0.15,
    "finished":3,"favorite":3,"three_completed":2,"first_episode":0.5,
    "skip":1,"genre":2,"next_season":1}'::jsonb) d
  cross join (select public._setting('reco_weights') v) s
$$;
insert into public.app_settings(key, value, description) values
  ('reco_weights', public._reco_weights(), 'Trọng số gợi ý; xem docs/recommendations.md') on conflict do nothing;

-- Đọc tương tác của chính JWT một lần, tránh truy vấn từng tập cho từng ứng viên.
create function public._reco_history() returns table(
  drama_id uuid, finished boolean, completed_count bigint, first_seconds numeric, last_at timestamptz)
language sql stable security definer set search_path = '' as $$
  with totals as (
    select e.drama_id, count(*) n, max(episode_number) last_ep from public.episodes e group by e.drama_id
  )
  select v.drama_id, bool_or(v.completed and e.episode_number = t.last_ep)
      or count(*) filter(where v.completed) = max(t.n),
    count(*) filter(where v.completed), coalesce(max(v.max_position_seconds) filter(where e.episode_number=1), 0), max(v.last_at)
  from public.episode_views v join public.episodes e on e.id = v.episode_id
  join totals t on t.drama_id = v.drama_id
  where v.user_id = auth.uid() and v.max_position_seconds > 0
  group by v.drama_id
$$;

create function public._reco_candidates(p_include_adult boolean, p_feed boolean, p_exclude uuid[])
returns table(id uuid, score double precision, main_tag text, outside_top boolean, tier int)
language sql volatile security definer set search_path = '' as $$
  with config as materialized (
    select public._require_user() uid, public._reco_enabled(auth.uid()) enabled, public._reco_weights() w
  ), history as materialized (select * from public._reco_history()),
  signals as materialized (select s.* from public.feed_signals s, config c where s.user_id=c.uid and c.enabled),
  favorites as materialized (select f.* from public.favorites f, config c where f.user_id=c.uid and c.enabled),
  prefs as materialized (select p.* from public.user_genre_prefs p, config c where p.user_id=c.uid and c.enabled),
  interactions as materialized (
    select drama_id from history union select drama_id from favorites
    union select drama_id from signals where skip_count > 0 or open_count > 0
  ), mode as (
    select c.*, c.enabled and ((select count(*) from interactions) >= 2 or exists(select 1 from prefs)) personal from config c
  ), drama_points as (
    select i.drama_id,
      ((case when h.finished then (m.w->>'finished')::float8 else 0 end)
       + (case when f.drama_id is not null then (m.w->>'favorite')::float8 else 0 end)
       + (case when h.completed_count >= 3 then (m.w->>'three_completed')::float8 else 0 end)
       + (case when h.first_seconds >= 30 and not exists(
           select 1 from public.episode_views v join public.episodes e on e.id=v.episode_id
           where v.user_id=m.uid and v.drama_id=i.drama_id and e.episode_number>1 and v.max_position_seconds>0)
          then (m.w->>'first_episode')::float8 else 0 end)
       - least(coalesce(s.skip_count,0),3) * (m.w->>'skip')::float8)
       * power(0.5, greatest(extract(epoch from (now()-greatest(h.last_at,f.created_at,s.last_skip_at,s.last_open_at))),0)::float8 / 2592000) points
    from interactions i cross join mode m left join history h using(drama_id)
      left join favorites f using(drama_id) left join signals s using(drama_id) where m.personal
  ), tag_points as materialized (
    select tag, sum(points) points from (
      select lower(btrim(t)) tag, dp.points from drama_points dp join public.dramas d on d.id=dp.drama_id cross join unnest(d.tags) t
      union all select p.tag, (m.w->>'genre')::float8 from prefs p cross join mode m where m.personal
    ) a group by tag
  ), top_tags as materialized (select tag from tag_points order by points desc, tag limit 3),
  hot as (select p.drama_id, ln(1+sum(p.plays))::float8 heat from public.drama_daily_plays p
    where p.day between (now() at time zone 'UTC')::date-6 and (now() at time zone 'UTC')::date group by p.drama_id),
  base as materialized (
    select d.*, m.personal, m.enabled, m.w,
      coalesce(h.finished,false) and m.enabled finished,
      m.enabled and exists(select 1 from public.watch_history wh where wh.user_id=m.uid and wh.drama_id=d.id) watching,
      s.previous_skip_at >= now()-interval '14 days' skipped,
      coalesce(s.shown_count,0)>0 shown, coalesce(s.skip_count,0)>0 ever_skipped,
      coalesce((select sum(tp.points) from unnest(d.tags) t join tag_points tp on tp.tag=lower(btrim(t))),0) affinity,
      coalesce(hot.heat,0) heat,
      least(1.0,greatest(0.0,(60-extract(epoch from(now()-d.created_at))/86400)/53))::float8 fresh,
      not exists(select 1 from unnest(d.tags) t join top_tags tt on tt.tag=lower(btrim(t))) outside,
      case when m.enabled and d.season_group is not null and exists(
        select 1 from public.dramas prev join history ph on ph.drama_id=prev.id
          where prev.season_group=d.season_group and prev.season_number=d.season_number-1 and ph.finished)
        then (m.w->>'next_season')::float8 else 0 end bonus
    from public.dramas d cross join mode m left join history h on h.drama_id=d.id
    left join signals s on s.drama_id=d.id left join hot on hot.drama_id=d.id
    where d.is_published and (coalesce(p_include_adult,false) and not p_feed or d.age_rating<18)
      and (not p_feed or d.free_episodes>=1)
      and exists(select 1 from public.episodes e where e.drama_id=d.id and e.episode_number=1)
  ), normalized as (
    select b.*,
      case when max(affinity) over() > min(affinity) over()
        then (affinity-min(affinity) over())/(max(affinity) over()-min(affinity) over())
        when affinity>0 then 1 else 0 end a,
      heat / nullif(max(heat) over(),0) hot_score,
      case when max(sort_order) over()=min(sort_order) over() then 1 else
        (max(sort_order) over()::float8-sort_order)/(max(sort_order) over()::float8-min(sort_order) over()) end editorial,
      row_number() over(partition by coalesce('g:'||season_group,'d:'||id::text)
        order by finished, season_number nulls last, created_at, id) season_rank
    from base b
  )
  select n.id,
    case when personal then (w->>'affinity')::float8*a + (w->>'hot7d')::float8*coalesce(hot_score,0)
      + (w->>'freshness')::float8*fresh + (w->>'random')::float8*random() + bonus
    else (w->>'general_hot7d')::float8*coalesce(hot_score,0) + (w->>'general_freshness')::float8*fresh
      + (w->>'general_editorial')::float8*editorial + bonus end,
    coalesce(lower(btrim(tags[1])), ''), outside,
    case when n.id=any(p_exclude) then 3
      when finished or watching or coalesce(skipped,false) then 2
      when shown then case when ever_skipped then 2 else 1 end else 0 end
  from normalized n where season_rank=1
    and (p_feed or not (finished or watching or coalesce(skipped,false)))
$$;

-- Tham lam theo điểm, tối đa 50 * số phim phép so sánh trong bộ nhớ.
-- Ưu tiên tier trước; chỉ nới khi tier trước hết. Đa dạng khi có ứng viên thay thế.
create function public._reco_rank(p_include_adult boolean, p_feed boolean, p_exclude uuid[], p_limit int)
returns table(drama_id uuid, ord int)
language plpgsql volatile security definer set search_path = '' as $$
declare
  ids uuid[]; tags text[]; outside boolean[]; tiers int[];
  used boolean[]; n int; i int; j int; pick int; first_pick int;
  prev text; want_outside boolean; best_tier int; max_tier int;
begin
  select array_agg(c.id order by c.tier,c.score desc,c.id), array_agg(c.main_tag order by c.tier,c.score desc,c.id),
    array_agg(c.outside_top order by c.tier,c.score desc,c.id), array_agg(c.tier order by c.tier,c.score desc,c.id)
    into ids,tags,outside,tiers from public._reco_candidates(p_include_adult,p_feed,p_exclude) c;
  n:=coalesce(cardinality(ids),0); used:=array_fill(false,array[n]);
  max_tier:=case when tiers[1]<2 then 1 when tiers[1]=2 then 2 else 3 end;
  for j in 1..least(greatest(coalesce(p_limit,10),1),50) loop
    pick:=null; first_pick:=null; best_tier:=null; want_outside:=(j%5=0);
    for i in 1..n loop
      if tiers[i]>max_tier then exit; end if;
      if used[i] then continue; end if;
      if best_tier is null then best_tier:=tiers[i]; first_pick:=i; end if;
      if tiers[i]>best_tier then exit; end if;
      if tags[i] is distinct from prev and (not want_outside or outside[i]) then pick:=i; exit; end if;
    end loop;
    -- Khi không có phim ngoài top 3 phù hợp, vẫn ưu tiên tránh lặp tag chính.
    if pick is null and want_outside then
      for i in 1..n loop
        if not used[i] and tiers[i]=best_tier and tags[i] is distinct from prev then pick:=i; exit; end if;
      end loop;
    end if;
    pick:=coalesce(pick,first_pick); if pick is null then exit; end if;
    -- Không lặp p_exclude trong cùng trang còn phim chưa tải: trang ngắn trước khi quay vòng.
    if tiers[pick]=3 and j>1 and exists(select 1 from unnest(tiers) t where t<3) then exit; end if;
    used[pick]:=true; prev:=tags[pick]; drama_id:=ids[pick]; ord:=j; return next;
  end loop;
end $$;

create function public.get_personal_feed(p_exclude uuid[] default '{}', p_page_size int default 10)
returns json language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public._require_user();
  if cardinality(p_exclude)>500 then raise exception 'TOO_MANY_EXCLUSIONS'; end if;
  return (select coalesce(json_agg(json_build_object('drama_meta',public._drama_meta(d),
    'video_meta',public._video_meta(e,d,true)) order by r.ord),'[]'::json)
    from public._reco_rank(false,true,coalesce(p_exclude,'{}'),p_page_size) r
    join public.dramas d on d.id=r.drama_id join public.episodes e on e.drama_id=d.id and e.episode_number=1);
end $$;
create function public.get_for_you(p_limit int default 20, p_include_adult boolean default false)
returns json language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public._require_user();
  return (select coalesce(json_agg(public._drama_meta(d) order by r.ord),'[]'::json)
    from public._reco_rank(p_include_adult,false,'{}',coalesce(p_limit,20)) r join public.dramas d on d.id=r.drama_id);
end $$;

-- End-of-series recommendations: published metadata only. Episode access is
-- still checked by get_drama_list when the viewer chooses another drama.
create or replace function public.get_related_dramas(
  p_drama_id uuid,
  p_limit int default 6,
  p_include_adult boolean default false)
returns json
language sql stable security definer set search_path = '' as $$
  with finished as materialized (select h.drama_id from public._reco_history() h
    where h.finished and auth.uid() is not null and public._reco_enabled(auth.uid())), source as (
    select * from public.dramas where id = p_drama_id and is_published
  ), candidates as (
    select d.id, d.play_count, d.created_at,
      (select count(distinct lower(btrim(tag)))
       from unnest(d.tags) as tag
       where btrim(tag) <> '' and lower(btrim(tag)) in
         (select lower(btrim(tag)) from unnest(s.tags) as tag)) as shared_tags,
      row_number() over (
        partition by coalesce('group:' || d.season_group, 'drama:' || d.id::text)
        order by d.season_number nulls last, d.created_at, d.id) as season_rank
    from public.dramas d cross join source s
    where d.is_published and d.id <> s.id
      and not exists(select 1 from finished f where f.drama_id=d.id)
      and (s.season_group is null or d.season_group is distinct from s.season_group)
      and (coalesce(p_include_adult, false) or d.age_rating < 18)
      and exists (select 1 from public.episodes e where e.drama_id = d.id)
  ), ranked as (
    select id, row_number() over (
      order by shared_tags desc, play_count desc, created_at desc, id) as rn
    from candidates where season_rank = 1
    order by rn
    limit least(greatest(coalesce(p_limit, 6), 1), 12)
  )
  select coalesce(json_agg(public._drama_meta(d) order by r.rn), '[]'::json)
  from ranked r join public.dramas d on d.id = r.id
$$;

revoke all on function public.get_related_dramas(uuid, int, boolean) from public, anon;
grant execute on function public.get_related_dramas(uuid, int, boolean) to authenticated;

revoke all on function public._reco_enabled(uuid), public._normalize_drama_tags(text[]), public._reco_weights(),
  public._reco_history(), public._reco_candidates(boolean,boolean,uuid[]), public._reco_rank(boolean,boolean,uuid[],int)
  from public, anon, authenticated;
revoke all on function public.save_progress(uuid,int,int), public.record_play(uuid), public.record_feed_signals(jsonb),
  public.set_genre_prefs(text[]), public.get_genre_prefs(), public.get_personal_feed(uuid[],int), public.get_for_you(int,boolean)
  from public, anon;
grant execute on function public.save_progress(uuid,int,int), public.record_play(uuid), public.record_feed_signals(jsonb),
  public.set_genre_prefs(text[]), public.get_genre_prefs(), public.get_personal_feed(uuid[],int), public.get_for_you(int,boolean)
  to authenticated;
