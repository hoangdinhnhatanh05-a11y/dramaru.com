-- Giai đoạn 3 của gợi ý (P0 + P1 trong docs/recommendations-research.md):
-- 1. Biên cấu hình riêng cho từng khoá reco_weights + đưa các hằng số hardcode vào app_settings.
-- 2. Index phủ feed_signals(drama_id) cho _reco_explore().
-- 3. Tín hiệu «Не интересно» (hide → feed_signals.hidden_at), phân rã skip theo cửa sổ, giới hạn bỏ dở,
--    chuẩn hoá ngưỡng tập 1 theo độ dài, bổ sung điểm xem tiếp tập > 1 (continued) và mở khoá (unlocked),
--    sửa lỗi chuyển chế độ cold-start sau 2 preview 5 giây.
-- 4. Sửa lỗi điều kiện explore_every (1, 2, 3 hoạt động đúng) và thêm slot ngẫu nhiên có log (random_every).
-- 5. Bảng reco_impressions ghi nhận hiển thị (vị trí, bề mặt, slot, request_id, algo), tự xoá khi rút đồng ý
--    và hàm dọn định kỳ prune_reco_impressions().

-- ------------------------------------------------------------------ 1. tham số reco_weights
create or replace function public._reco_weights() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(d.key, case when jsonb_typeof(s.v->d.key) = 'number'
      then to_jsonb(least(greatest((s.v->>d.key)::numeric, d.lo), d.hi)) else d.value end)
  from (values
    ('affinity', '0.50'::jsonb, 0::numeric, 10::numeric),
    ('cowatch', '0.20'::jsonb, 0, 10),
    ('hot7d', '0.25'::jsonb, 0, 10),
    ('freshness', '0.15'::jsonb, 0, 10),
    ('random', '0.10'::jsonb, 0, 10),
    ('general_hot7d', '0.60'::jsonb, 0, 10),
    ('general_freshness', '0.25'::jsonb, 0, 10),
    ('general_editorial', '0.15'::jsonb, 0, 10),
    ('finished', '3'::jsonb, 0, 10),
    ('favorite', '3'::jsonb, 0, 10),
    ('three_completed', '2'::jsonb, 0, 10),
    ('first_episode', '0.5'::jsonb, 0, 10),
    ('skip', '1'::jsonb, 0, 10),
    ('open', '1'::jsonb, 0, 10),
    ('genre', '2'::jsonb, 0, 10),
    ('next_season', '1'::jsonb, 0, 10),
    ('diversity_decay', '0.7'::jsonb, 0, 10),
    ('diversity_floor', '0.3'::jsonb, 0, 10),
    ('diversity_window', '5'::jsonb, 0, 10),
    ('explore_every', '5'::jsonb, 0, 10),
    ('explore_days', '14'::jsonb, 1, 365),
    ('hide', '3'::jsonb, 0, 10),
    ('continued', '1'::jsonb, 0, 10),
    ('unlocked', '2'::jsonb, 0, 10),
    ('random_every', '20'::jsonb, 0, 100),
    ('outside_every', '5'::jsonb, 0, 50),
    ('affinity_half_life_days', '30'::jsonb, 1, 365),
    ('skip_window_days', '14'::jsonb, 1, 90),
    ('hide_days', '180'::jsonb, 1, 3650),
    ('abandon_days', '60'::jsonb, 1, 3650),
    ('impression_retention_days', '90'::jsonb, 1, 3650)
  ) d(key, value, lo, hi)
  cross join (select coalesce(public._setting('reco_weights'), '{}'::jsonb) v) s
$$;
update public.app_settings set value = public._reco_weights() || value where key = 'reco_weights';

-- ------------------------------------------------------------------ 2. index và tối ưu _reco_explore
create index feed_signals_drama_idx
  on public.feed_signals(drama_id) include (shown_count, open_count);

-- Materialize _reco_weights() để không gọi lại trên từng dòng dramas, và dùng count(*)
-- để tận dụng Index-Only Scan trên feed_signals_drama_idx (s.shown_count > 0 tự loại dòng NULL).
create or replace function public._reco_explore() returns table(drama_id uuid, ucb double precision)
language sql stable security definer set search_path = '' as $$
  with w as materialized (select public._reco_weights() w),
  fresh as (
    select d.id,
      count(*) filter (where s.shown_count > 0)::float8 n,
      count(*) filter (where s.open_count > 0)::float8 opens
    from public.dramas d cross join w left join public.feed_signals s on s.drama_id = d.id
    where d.is_published
      and coalesce(d.published_at, d.created_at) > now() - make_interval(days => round((w.w->>'explore_days')::numeric)::int)
    group by d.id
  ), total as (select greatest(sum(n), 1) n from fresh)
  select f.id, case when f.n = 0 then 1e6
    else least(f.opens / f.n, 1) + sqrt(2 * ln(t.n + 1) / f.n) end
  from fresh f cross join total t
$$;

-- ------------------------------------------------------------------ 3. tín hiệu «Не интересно» (hide)
alter table public.feed_signals add column hidden_at timestamptz;

create or replace function public.record_feed_signals(p_events jsonb) returns void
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
    if v_kind is null or v_kind not in ('shown','skip','open','hide') then continue; end if;
    begin v_id := (v_event->>'drama_id')::uuid;
    exception when invalid_text_representation then continue; end;
    if not exists(select 1 from public.dramas where id = v_id and is_published) then continue; end if;
    insert into public.feed_signals(
      user_id, drama_id, shown_count, last_shown_at, skip_count, last_skip_at, open_count, last_open_at, hidden_at
    ) values (
      v_uid, v_id,
      (v_kind = 'shown')::int, case when v_kind = 'shown' then now() end,
      (v_kind = 'skip')::int, case when v_kind = 'skip' then now() end,
      (v_kind = 'open')::int, case when v_kind = 'open' then now() end,
      case when v_kind = 'hide' then now() end
    )
    on conflict(user_id, drama_id) do update set
      shown_count = least(public.feed_signals.shown_count::bigint + excluded.shown_count, 2147483647),
      last_shown_at = coalesce(excluded.last_shown_at, public.feed_signals.last_shown_at),
      skip_count = least(public.feed_signals.skip_count::bigint + excluded.skip_count, 2147483647),
      previous_skip_at = case when v_kind = 'skip' then public.feed_signals.last_skip_at else public.feed_signals.previous_skip_at end,
      last_skip_at = coalesce(excluded.last_skip_at, public.feed_signals.last_skip_at),
      open_count = least(public.feed_signals.open_count::bigint + excluded.open_count, 2147483647),
      last_open_at = coalesce(excluded.last_open_at, public.feed_signals.last_open_at),
      hidden_at = coalesce(excluded.hidden_at, public.feed_signals.hidden_at);
  end loop;
end $$;

-- ------------------------------------------------------------------ 4. ứng viên và điểm cá nhân
create or replace function public._reco_candidates(p_include_adult boolean, p_feed boolean, p_exclude uuid[], p_seed text)
returns table(id uuid, score double precision, main_tag text, outside_top boolean, tier int)
language sql volatile security definer set search_path = '' as $$
  with config as materialized (
    select public._require_user() uid, public._reco_enabled(auth.uid()) enabled, public._reco_weights() w,
      public._ensure_drama_cowatch() ensured
  ), cfg as materialized (
    select c.*,
      make_interval(days => round((c.w->>'skip_window_days')::numeric)::int) skip_iv,
      make_interval(days => round((c.w->>'hide_days')::numeric)::int) hide_iv,
      make_interval(days => round((c.w->>'abandon_days')::numeric)::int) abandon_iv,
      (c.w->>'affinity_half_life_days')::float8 * 86400.0 half_life_sec
    from config c
  ), history as materialized (select * from public._reco_history()),
  signals as materialized (select s.* from public.feed_signals s, cfg c where s.user_id = c.uid and c.enabled),
  favorites as materialized (select f.* from public.favorites f, cfg c where f.user_id = c.uid and c.enabled),
  prefs as materialized (select p.* from public.user_genre_prefs p, cfg c where p.user_id = c.uid and c.enabled),
  user_unlocks as materialized (
    select e.drama_id, max(u.created_at) last_at
    from public.unlocks u join public.episodes e on e.id = u.episode_id, cfg c
    where u.user_id = c.uid and c.enabled
    group by e.drama_id
  ),
  later_ep as materialized (
    select distinct v.drama_id
    from public.episode_views v join public.episodes e on e.id = v.episode_id, cfg c
    where v.user_id = c.uid and c.enabled and e.episode_number > 1 and v.max_position_seconds > 0
  ),
  interactions as materialized (
    select drama_id from history
    union select drama_id from favorites
    union select drama_id from user_unlocks
    union select drama_id from signals where skip_count > 0 or open_count > 0 or hidden_at is not null
  ),
  -- Chỉ bật chế độ cá nhân khi có chọn thể loại hoặc >= 2 phim đã tương tác thật (tránh lật sau 2 preview 5s).
  engaged as materialized (
    select drama_id from history where first_seconds >= 30 or completed_count > 0
    union select drama_id from favorites
    union select drama_id from user_unlocks
    union select drama_id from signals where skip_count > 0 or open_count > 0 or hidden_at is not null
  ),
  mode as (
    select c.*, c.enabled and ((select count(*) from engaged) >= 2 or exists(select 1 from prefs)) personal from cfg c
  ),
  drama_points as materialized (
    select i.drama_id,
      coalesce(s.hidden_at >= now() - m.hide_iv, false) hidden,
      ((case when h.finished then (m.w->>'finished')::float8 else 0 end)
       + (case when f.drama_id is not null then (m.w->>'favorite')::float8 else 0 end)
       + (case when h.completed_count >= 3 then (m.w->>'three_completed')::float8 else 0 end)
       + (case when h.first_seconds >= least(30::numeric, 0.5 * coalesce(nullif(greatest(e1.duration_seconds, 0), 0), 60))
             and le.drama_id is null
          then (m.w->>'first_episode')::float8 else 0 end)
       + (case when le.drama_id is not null then (m.w->>'continued')::float8 else 0 end)
       + (case when u.drama_id is not null then (m.w->>'unlocked')::float8 else 0 end)
       + (case when s.open_count > 0 then (m.w->>'open')::float8 else 0 end)
       - least(coalesce(s.skip_count, 0), 3) * (m.w->>'skip')::float8
       - (case when s.hidden_at >= now() - m.hide_iv then (m.w->>'hide')::float8 else 0 end))
       * power(0.5, greatest(extract(epoch from (now() - greatest(
           h.last_at, f.created_at, u.last_at, s.last_skip_at, s.last_open_at, s.hidden_at
         ))), 0)::float8 / m.half_life_sec) points
    from interactions i cross join mode m
      left join history h using (drama_id)
      left join favorites f using (drama_id)
      left join user_unlocks u using (drama_id)
      left join later_ep le using (drama_id)
      left join signals s using (drama_id)
      left join public.episodes e1 on e1.drama_id = i.drama_id and e1.episode_number = 1
    where m.personal
  ),
  tag_points as materialized (
    select tag, sum(points) points from (
      select lower(btrim(t)) tag, dp.points
      from drama_points dp join public.dramas d on d.id = dp.drama_id cross join unnest(d.tags) t
      union all select p.tag, (m.w->>'genre')::float8 from prefs p cross join mode m where m.personal
    ) a group by tag
  ),
  top_tags as materialized (select tag from tag_points order by points desc, tag limit 3),
  -- SAR: phim hay được xem cùng phim yêu thích (+), hoặc bị hạ nếu cùng nhóm với phim đã ấn «Не интересно» (-).
  cowatch as materialized (
    select c.b drama_id, sum(dp.points * c.jaccard)::float8 cw
    from drama_points dp join public.drama_cowatch c on c.a = dp.drama_id
    where dp.points > 0 or dp.hidden
    group by c.b
  ),
  hot as (
    select p.drama_id, ln(1 + sum(p.weighted_viewers))::float8 heat
    from public.drama_daily_plays p
    where p.day between (now() at time zone 'UTC')::date - 6 and (now() at time zone 'UTC')::date
    group by p.drama_id
  ),
  base as materialized (
    select d.*, m.personal, m.enabled, m.w,
      coalesce(h.finished, false) and m.enabled finished,
      m.enabled and exists(
        select 1 from public.watch_history wh
        where wh.user_id = m.uid and wh.drama_id = d.id and wh.updated_at >= now() - m.abandon_iv
      ) watching,
      s.previous_skip_at >= now() - m.skip_iv skipped,
      coalesce(s.shown_count, 0) > 0 shown,
      s.last_skip_at >= now() - m.skip_iv recent_skip,
      coalesce(s.hidden_at >= now() - m.hide_iv, false) hidden,
      coalesce((select sum(tp.points) from unnest(d.tags) t join tag_points tp on tp.tag = lower(btrim(t))), 0) affinity,
      coalesce(hot.heat, 0) heat, coalesce(cw.cw, 0) cw,
      least(1.0, greatest(0.0, (60 - extract(epoch from (now() - coalesce(d.published_at, d.created_at))) / 86400) / 53))::float8 fresh,
      not exists(select 1 from unnest(d.tags) t join top_tags tt on tt.tag = lower(btrim(t))) outside,
      case when m.enabled and d.season_group is not null and exists(
        select 1 from public.dramas prev join history ph on ph.drama_id = prev.id
          where prev.season_group = d.season_group and prev.season_number = d.season_number - 1 and ph.finished)
        then (m.w->>'next_season')::float8 else 0 end bonus
    from public.dramas d cross join mode m
      left join history h on h.drama_id = d.id
      left join signals s on s.drama_id = d.id
      left join hot on hot.drama_id = d.id
      left join cowatch cw on cw.drama_id = d.id
    where d.is_published and (coalesce(p_include_adult, false) and not p_feed or d.age_rating < 18)
      and (not p_feed or d.free_episodes >= 1)
      and exists(select 1 from public.episodes e where e.drama_id = d.id and e.episode_number = 1)
  ),
  normalized as (
    select b.*,
      case when max(affinity) over() > min(affinity) over()
        then (affinity - min(affinity) over()) / (max(affinity) over() - min(affinity) over())
        when affinity > 0 then 1 else 0 end a,
      heat / nullif(max(heat) over(), 0) hot_score,
      cw / nullif(max(abs(cw)) over(), 0) cowatch_score,
      case when max(sort_order) over() = min(sort_order) over() then 1 else
        (max(sort_order) over()::float8 - sort_order) / (max(sort_order) over()::float8 - min(sort_order) over()) end editorial,
      row_number() over(partition by coalesce('g:' || season_group, 'd:' || id::text)
        order by finished, season_number nulls last, created_at, id) season_rank
    from base b
  )
  select n.id,
    case when personal then (w->>'affinity')::float8 * a + (w->>'cowatch')::float8 * coalesce(cowatch_score, 0)
      + (w->>'hot7d')::float8 * coalesce(hot_score, 0)
      + (w->>'freshness')::float8 * fresh
      + (w->>'random')::float8 * (case when p_seed is null then random()
          else abs(hashtextextended(p_seed || n.id::text, 0) % 1000000) / 1000000.0 end)
      + bonus
    else (w->>'general_hot7d')::float8 * coalesce(hot_score, 0) + (w->>'general_freshness')::float8 * fresh
      + (w->>'general_editorial')::float8 * editorial + bonus end,
    coalesce(lower(btrim(tags[1])), ''), outside,
    case when n.id = any(p_exclude) then 3
      when finished or watching or coalesce(skipped, false) then 2
      when shown then case when coalesce(recent_skip, false) then 2 else 1 end else 0 end
  from normalized n
  where season_rank = 1
    and not coalesce(hidden, false)
    and (p_feed or not (finished or watching or coalesce(skipped, false)))
$$;

-- ------------------------------------------------------------------ 5. xếp thứ tự + sửa explore_every + slot ngẫu nhiên
drop function public._reco_rank(boolean, boolean, uuid[], int);

create function public._reco_rank(p_include_adult boolean, p_feed boolean, p_exclude uuid[], p_limit int)
returns table(drama_id uuid, ord int, slot text)
language plpgsql volatile security definer set search_path = '' as $$
declare
  w jsonb := public._reco_weights();
  v_decay float8 := (w->>'diversity_decay')::float8;
  v_floor float8 := (w->>'diversity_floor')::float8;
  v_window int := greatest(round((w->>'diversity_window')::numeric)::int, 0);
  v_every int := greatest(round((w->>'explore_every')::numeric)::int, 0);
  v_off int := least(3, v_every);
  v_rand_every int := greatest(round((w->>'random_every')::numeric)::int, 0);
  v_out_every int := greatest(round((w->>'outside_every')::numeric)::int, 0);
  ids uuid[]; tags text[]; outside boolean[]; tiers int[]; scores float8[]; ucbs float8[];
  picked text[] := '{}';
  used boolean[]; n int; i int; j int; k int; pick int; best_tier int; max_tier int;
  want_outside boolean; eff float8; best_eff float8; best_k int; pass int; m int; lo int;
  v_slot text; elig_cnt int; rand_target int; seen_cnt int;
begin
  select array_agg(c.id order by c.tier, c.score desc, c.id),
    array_agg(c.main_tag order by c.tier, c.score desc, c.id),
    array_agg(c.outside_top order by c.tier, c.score desc, c.id),
    array_agg(c.tier order by c.tier, c.score desc, c.id),
    array_agg(greatest(c.score, 0) order by c.tier, c.score desc, c.id),
    array_agg(e.ucb order by c.tier, c.score desc, c.id)
    into ids, tags, outside, tiers, scores, ucbs
    from public._reco_candidates(p_include_adult, p_feed, p_exclude) c
    left join public._reco_explore() e on e.drama_id = c.id;
  n := coalesce(cardinality(ids), 0); used := array_fill(false, array[n]);
  if n = 0 then return; end if;
  max_tier := case when tiers[1] < 2 then 1 when tiers[1] = 2 then 2 else 3 end;
  for j in 1..least(greatest(coalesce(p_limit, 10), 1), 50) loop
    pick := null; best_tier := null; v_slot := 'rank';
    for i in 1..n loop
      if tiers[i] > max_tier then exit; end if;
      if not used[i] then best_tier := tiers[i]; exit; end if;
    end loop;
    if best_tier is null then exit; end if;

    -- Khám phá phim mới (UCB1): j >= v_off và (j - v_off) % v_every = 0 (hoạt động cả khi v_every = 1, 2, 3).
    if v_every > 0 and j >= v_off and (j - v_off) % v_every = 0 then
      for i in 1..n loop
        if tiers[i] > best_tier then exit; end if;
        if not used[i] and tiers[i] = best_tier and ucbs[i] is not null
           and (pick is null or ucbs[i] > ucbs[pick]) then pick := i; end if;
      end loop;
      if pick is not null then v_slot := 'explore'; end if;
    end if;

    -- Slot ngẫu nhiên đồng đều (KuaiRand/LinUCB) để khám phá long-tail và tạo log không thiên lệch.
    if pick is null and v_rand_every > 0 and j % v_rand_every = 0 then
      elig_cnt := 0;
      for i in 1..n loop
        if tiers[i] > best_tier then exit; end if;
        if not used[i] and tiers[i] = best_tier then elig_cnt := elig_cnt + 1; end if;
      end loop;
      if elig_cnt > 0 then
        rand_target := 1 + least(elig_cnt - 1, floor(random() * elig_cnt)::int);
        seen_cnt := 0;
        for i in 1..n loop
          if tiers[i] > best_tier then exit; end if;
          if not used[i] and tiers[i] = best_tier then
            seen_cnt := seen_cnt + 1;
            if seen_cnt = rand_target then pick := i; v_slot := 'random'; exit; end if;
          end if;
        end loop;
      end if;
    end if;

    want_outside := (v_out_every > 0 and j % v_out_every = 0);
    pass := case when want_outside then 1 else 2 end;
    while pick is null and pass <= 2 loop
      best_eff := null; best_k := null;
      lo := greatest(cardinality(picked) - v_window + 1, 1);
      for i in 1..n loop
        if tiers[i] > best_tier then exit; end if;
        if used[i] or tiers[i] <> best_tier or (pass = 1 and not outside[i]) then continue; end if;
        if best_eff is not null and scores[i] < best_eff then exit; end if;
        k := 0;
        for m in lo..cardinality(picked) loop
          if picked[m] = tags[i] then k := k + 1; end if;
        end loop;
        eff := scores[i] * greatest(v_floor, power(v_decay, k));
        if best_eff is null or eff > best_eff or (eff = best_eff and k < best_k) then
          pick := i; best_eff := eff; best_k := k;
        end if;
      end loop;
      if pick is not null then
        v_slot := case when pass = 1 then 'outside' else 'rank' end;
      end if;
      pass := pass + 1;
    end loop;
    if pick is null then exit; end if;
    if tiers[pick] = 3 and j > 1 and exists(select 1 from unnest(tiers) t where t < 3) then exit; end if;
    used[pick] := true; picked := picked || tags[pick];
    drama_id := ids[pick]; ord := j; slot := v_slot; return next;
  end loop;
end $$;

-- ------------------------------------------------------------------ 6. bảng log hiển thị reco_impressions
create table public.reco_impressions (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  drama_id uuid not null references public.dramas(id) on delete cascade,
  surface text not null check (surface in ('feed', 'for_you')),
  position smallint not null,
  slot text not null,
  request_id uuid not null,
  algo text not null,
  created_at timestamptz not null default now()
);
create index reco_impressions_user_idx on public.reco_impressions(user_id, created_at desc);
create index reco_impressions_drama_idx on public.reco_impressions(drama_id, created_at desc);

alter table public.reco_impressions enable row level security;
revoke all on public.reco_impressions from public, anon, authenticated;

create trigger registered_account_only before insert or update on public.reco_impressions
  for each row execute function public._registered_data_only('user_id');

-- Rút đồng ý gợi ý hoặc xử lý dữ liệu cá nhân → xoá sạch log hiển thị của tài khoản đó.
create function public._purge_impressions_on_consent_withdrawal() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.consent_type in ('recommendations', 'pd_processing') and not new.granted then
    delete from public.reco_impressions where user_id = new.user_id;
  end if;
  return new;
end $$;
create trigger purge_impressions_on_consent_withdrawal
  after insert on public.consents
  for each row execute function public._purge_impressions_on_consent_withdrawal();

-- Dọn log hiển thị cũ hơn impression_retention_days ngày (gọi từ deploy/scripts/refresh-reco.sh).
create function public.prune_reco_impressions() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_days int := round((public._reco_weights()->>'impression_retention_days')::numeric)::int;
  v_deleted int;
begin
  delete from public.reco_impressions
  where created_at < now() - make_interval(days => v_days);
  get diagnostics v_deleted = row_count;
  return v_deleted;
end $$;

create or replace function public.get_personal_feed(p_exclude uuid[] default '{}', p_page_size int default 10)
returns json language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_req uuid := gen_random_uuid();
  v_log boolean := public._reco_enabled(v_uid) and public._is_registered_user(v_uid);
  v_json json;
begin
  if cardinality(p_exclude) > 500 then raise exception 'TOO_MANY_EXCLUSIONS'; end if;
  with r as materialized (
    select * from public._reco_rank(false, true, coalesce(p_exclude, '{}'), p_page_size)
  ), logged as (
    insert into public.reco_impressions(user_id, drama_id, surface, position, slot, request_id, algo)
    select v_uid, r.drama_id, 'feed', r.ord::smallint, r.slot, v_req, 'reco-v3'
    from r where v_log
    returning 1
  )
  select coalesce(json_agg(json_build_object(
      'drama_meta', public._drama_meta(d),
      'video_meta', public._video_meta(e, d, true)
    ) order by r.ord), '[]'::json)
    into v_json
  from r
    join public.dramas d on d.id = r.drama_id
    join public.episodes e on e.drama_id = d.id and e.episode_number = 1;
  return v_json;
end $$;

create or replace function public.get_for_you(p_limit int default 20, p_include_adult boolean default false)
returns json language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_req uuid := gen_random_uuid();
  v_log boolean := public._reco_enabled(v_uid) and public._is_registered_user(v_uid);
  v_json json;
begin
  with r as materialized (
    select * from public._reco_rank(p_include_adult, false, '{}', coalesce(p_limit, 20))
  ), logged as (
    insert into public.reco_impressions(user_id, drama_id, surface, position, slot, request_id, algo)
    select v_uid, r.drama_id, 'for_you', r.ord::smallint, r.slot, v_req, 'reco-v3'
    from r where v_log
    returning 1
  )
  select coalesce(json_agg(public._drama_meta(d) order by r.ord), '[]'::json)
    into v_json
  from r join public.dramas d on d.id = r.drama_id;
  return v_json;
end $$;

-- ------------------------------------------------------------------ 7. phân quyền
revoke all on function public._reco_weights(),
  public._reco_explore(),
  public._reco_candidates(boolean, boolean, uuid[], text),
  public._reco_rank(boolean, boolean, uuid[], int),
  public._purge_impressions_on_consent_withdrawal(),
  public.prune_reco_impressions()
  from public, anon, authenticated;
grant execute on function public.prune_reco_impressions() to service_role;

revoke all on function public.record_feed_signals(jsonb),
  public.get_personal_feed(uuid[], int),
  public.get_for_you(int, boolean)
  from public, anon;
grant execute on function public.record_feed_signals(jsonb),
  public.get_personal_feed(uuid[], int),
  public.get_for_you(int, boolean)
  to authenticated;
