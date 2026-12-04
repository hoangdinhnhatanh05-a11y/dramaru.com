-- Giai đoạn 2 của gợi ý (xem docs/recommendations.md, mục «Co-watch, đa dạng, khám phá»).
--
-- 1. Co-watch kiểu SAR (Microsoft recommenders): drama_cowatch(a, b) = số người đã xem thật cả hai phim
--    và Jaccard = cooc / (n_a + n_b - cooc). Chỉ người còn bật gợi ý; cặp có < cowatch_min người bị bỏ.
--    Dùng cho phim liên quan (0.6·thẻ IDF + 0.4·co-watch) và hạng `cowatch` trong điểm cá nhân.
-- 2. Đa dạng mềm (ý tưởng author-diversity của X): điểm × max(sàn, decay^k), k = số lần thẻ chính
--    đã xuất hiện trong 5 vị trí gần nhất; thay luật cứng «không trùng thẻ chính liền nhau».
-- 3. Khám phá phim mới (bandit UCB1): vị trí 3, 8, 13… của feed và «Для вас» dành cho phim đăng chưa
--    tới explore_days ngày, chọn theo tỷ lệ mở + sqrt(2·ln N / n) từ phản ứng tổng hợp trong feed.

-- ------------------------------------------------------------------ tham số
create or replace function public._rank_weights() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(d.key, case when jsonb_typeof(s.v->d.key) = 'number'
      then to_jsonb(least(greatest((s.v->>d.key)::numeric, d.lo), d.hi)) else d.value end)
  from (values
    ('guest_weight', '0.5'::jsonb, 0::numeric, 1::numeric),
    ('trend_half_life_days', '3'::jsonb, 0.5, 30),
    ('top_min_seconds', '30'::jsonb, 0, 600),
    ('top_episodes', '3'::jsonb, 1, 20),
    ('top_window_days', '90'::jsonb, 7, 365),
    ('cowatch_min', '3'::jsonb, 1, 1000),
    ('cowatch_window_days', '180'::jsonb, 7, 730),
    ('related_tags', '0.6'::jsonb, 0, 1),
    ('related_cowatch', '0.4'::jsonb, 0, 1)
  ) d(key, value, lo, hi)
  cross join (select coalesce(public._setting('rank_weights'), '{}'::jsonb) v) s
$$;
update public.app_settings set value = public._rank_weights() || value where key = 'rank_weights';

create or replace function public._reco_weights() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(d.key, case when jsonb_typeof(s.v->d.key) = 'number'
      then to_jsonb(least(greatest((s.v->>d.key)::numeric, 0), 10)) else d.value end)
  from jsonb_each('{"affinity":0.50,"cowatch":0.20,"hot7d":0.25,"freshness":0.15,"random":0.10,
    "general_hot7d":0.60,"general_freshness":0.25,"general_editorial":0.15,
    "finished":3,"favorite":3,"three_completed":2,"first_episode":0.5,
    "skip":1,"open":1,"genre":2,"next_season":1,
    "diversity_decay":0.7,"diversity_floor":0.3,"diversity_window":5,
    "explore_every":5,"explore_days":14}'::jsonb) d
  cross join (select public._setting('reco_weights') v) s
$$;
-- Giữ nguyên trọng số đã chỉnh; chỉ bổ sung khóa mới.
update public.app_settings set value = public._reco_weights() || value where key = 'reco_weights';

-- ------------------------------------------------------------------ 1. co-watch
create table public.drama_cowatch (
  a uuid not null references public.dramas(id) on delete cascade,
  b uuid not null references public.dramas(id) on delete cascade,
  cooc int not null,
  jaccard double precision not null,
  primary key (a, b)
);
create table public.drama_cowatch_state (
  id boolean primary key default true check (id),
  refreshed_at timestamptz not null default '-infinity'
);
insert into public.drama_cowatch_state default values;
alter table public.drama_cowatch enable row level security;
alter table public.drama_cowatch_state enable row level security;
revoke all on public.drama_cowatch, public.drama_cowatch_state from public, anon, authenticated;

create function public.refresh_drama_cowatch() returns void
language plpgsql security definer set search_path = '' as $$
declare
  w jsonb := public._rank_weights();
  v_min int := round((w->>'cowatch_min')::numeric)::int;
  v_since timestamptz := now() - make_interval(days => round((w->>'cowatch_window_days')::numeric)::int);
begin
  delete from public.drama_cowatch;
  insert into public.drama_cowatch(a, b, cooc, jaccard)
  with seen as (
    -- «đã xem thật»: tập 1 ≥ 30 giây hoặc hoàn tất một tập
    select distinct v.user_id, v.drama_id
    from public.episode_views v
      join public.episodes e on e.id = v.episode_id
      join public.dramas d on d.id = v.drama_id and d.is_published
    where v.last_at >= v_since and (v.completed or (e.episode_number = 1 and v.max_position_seconds >= 30))
  ), allowed as (
    select u.user_id from (select distinct user_id from seen) u where public._reco_enabled(u.user_id)
  ), watchers as (
    select s.* from seen s join allowed using (user_id)
  ), sizes as (
    select drama_id, count(*) n from watchers group by drama_id
  ), pairs as (
    select x.drama_id a, y.drama_id b, count(*) cooc
    from watchers x join watchers y on x.user_id = y.user_id and x.drama_id <> y.drama_id
    group by x.drama_id, y.drama_id
    having count(*) >= v_min
  )
  select p.a, p.b, p.cooc, p.cooc::float8 / (sa.n + sb.n - p.cooc)
  from pairs p join sizes sa on sa.drama_id = p.a join sizes sb on sb.drama_id = p.b;
  update public.drama_cowatch_state set refreshed_at = now();
end $$;

-- Tính lại tối đa mỗi 6 giờ khi được dùng; máy chủ chạy thêm deploy/scripts/refresh-reco.sh mỗi giờ.
create function public._ensure_drama_cowatch() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if (select refreshed_at from public.drama_cowatch_state) > now() - interval '6 hours' then return; end if;
  if not pg_try_advisory_xact_lock(hashtextextended('drama-cowatch', 0)) then return; end if;
  if (select refreshed_at from public.drama_cowatch_state) > now() - interval '6 hours' then return; end if;
  perform public.refresh_drama_cowatch();
end $$;

-- Phim liên quan: 0.6·(Σ IDF thẻ trùng, chuẩn hóa) + 0.4·(Jaccard co-watch, chuẩn hóa).
create or replace function public._related_dramas(
  p_drama_id uuid,
  p_limit int,
  p_include_adult boolean, p_exclude_finished boolean)
returns json
language sql volatile security definer set search_path = '' as $$
  with ensure as materialized (select public._ensure_drama_rank_stats(), public._ensure_drama_cowatch()),
  w as materialized (select public._rank_weights() w),
  finished as materialized (select h.drama_id from public._reco_history() h
    where h.finished and auth.uid() is not null and coalesce(p_exclude_finished, false)), source as (
    select * from public.dramas where id = p_drama_id and is_published
  ), source_tags as materialized (
    select distinct lower(btrim(tag)) tag from source s cross join unnest(s.tags) tag where btrim(tag) <> ''
  ), idf as materialized (
    select i.tag, i.idf from public._tag_idf() i join source_tags st on st.tag = i.tag
  ), cowatch as materialized (
    select c.b, c.jaccard from public.drama_cowatch c where c.a = p_drama_id
  ), candidates as (
    select d.id, coalesce(r.trend, 0) trend, d.play_count, coalesce(d.published_at, d.created_at) published_at,
      (select coalesce(sum(i.idf), 0) from idf i
       where i.tag in (select lower(btrim(tag)) from unnest(d.tags) tag)) as shared,
      coalesce(cw.jaccard, 0) as jac,
      row_number() over (
        partition by coalesce('group:' || d.season_group, 'drama:' || d.id::text)
        order by d.season_number nulls last, d.created_at, d.id) as season_rank
    from public.dramas d cross join source s cross join ensure
      left join public.drama_rank_stats r on r.drama_id = d.id
      left join cowatch cw on cw.b = d.id
    where d.is_published and d.id <> s.id
      and not exists(select 1 from finished f where f.drama_id=d.id)
      and (s.season_group is null or d.season_group is distinct from s.season_group)
      and (coalesce(p_include_adult, false) or d.age_rating < 18)
      and exists (select 1 from public.episodes e where e.drama_id = d.id)
  ), scored as (
    select c.*,
      (w.w->>'related_tags')::float8 * coalesce(shared / nullif(max(shared) over (), 0), 0)
      + (w.w->>'related_cowatch')::float8 * coalesce(jac / nullif(max(jac) over (), 0), 0) as score
    from candidates c cross join w where season_rank = 1
  ), ranked as (
    select id, row_number() over (
      order by score desc, shared desc, trend desc, play_count desc, published_at desc, id) as rn
    from scored
    order by rn
    limit least(greatest(coalesce(p_limit, 6), 1), 12)
  )
  select coalesce(json_agg(public._drama_meta(d) order by r.rn), '[]'::json)
  from ranked r join public.dramas d on d.id = r.id
$$;

-- Điểm cá nhân thêm hạng co-watch (trọng số reco_weights.cowatch); phần còn lại như 20261203000200.
create or replace function public._reco_candidates(p_include_adult boolean, p_feed boolean, p_exclude uuid[], p_seed text)
returns table(id uuid, score double precision, main_tag text, outside_top boolean, tier int)
language sql volatile security definer set search_path = '' as $$
  with config as materialized (
    select public._require_user() uid, public._reco_enabled(auth.uid()) enabled, public._reco_weights() w,
      public._ensure_drama_cowatch() ensured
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
       + (case when s.open_count > 0 then (m.w->>'open')::float8 else 0 end)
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
  -- SAR: phim hay được xem cùng những phim người này thích (chỉ điểm dương, không tính phim bị bỏ qua)
  cowatch as materialized (
    select c.b drama_id, sum(dp.points * c.jaccard)::float8 cw
    from drama_points dp join public.drama_cowatch c on c.a = dp.drama_id
    where dp.points > 0
    group by c.b
  ),
  hot as (select p.drama_id, ln(1+sum(p.weighted_viewers))::float8 heat from public.drama_daily_plays p
    where p.day between (now() at time zone 'UTC')::date-6 and (now() at time zone 'UTC')::date group by p.drama_id),
  base as materialized (
    select d.*, m.personal, m.enabled, m.w,
      coalesce(h.finished,false) and m.enabled finished,
      m.enabled and exists(select 1 from public.watch_history wh where wh.user_id=m.uid and wh.drama_id=d.id) watching,
      s.previous_skip_at >= now()-interval '14 days' skipped,
      coalesce(s.shown_count,0)>0 shown, coalesce(s.skip_count,0)>0 ever_skipped,
      coalesce((select sum(tp.points) from unnest(d.tags) t join tag_points tp on tp.tag=lower(btrim(t))),0) affinity,
      coalesce(hot.heat,0) heat, coalesce(cw.cw,0) cw,
      least(1.0,greatest(0.0,(60-extract(epoch from(now()-coalesce(d.published_at,d.created_at)))/86400)/53))::float8 fresh,
      not exists(select 1 from unnest(d.tags) t join top_tags tt on tt.tag=lower(btrim(t))) outside,
      case when m.enabled and d.season_group is not null and exists(
        select 1 from public.dramas prev join history ph on ph.drama_id=prev.id
          where prev.season_group=d.season_group and prev.season_number=d.season_number-1 and ph.finished)
        then (m.w->>'next_season')::float8 else 0 end bonus
    from public.dramas d cross join mode m left join history h on h.drama_id=d.id
    left join signals s on s.drama_id=d.id left join hot on hot.drama_id=d.id left join cowatch cw on cw.drama_id=d.id
    where d.is_published and (coalesce(p_include_adult,false) and not p_feed or d.age_rating<18)
      and (not p_feed or d.free_episodes>=1)
      and exists(select 1 from public.episodes e where e.drama_id=d.id and e.episode_number=1)
  ), normalized as (
    select b.*,
      case when max(affinity) over() > min(affinity) over()
        then (affinity-min(affinity) over())/(max(affinity) over()-min(affinity) over())
        when affinity>0 then 1 else 0 end a,
      heat / nullif(max(heat) over(),0) hot_score,
      cw / nullif(max(cw) over(),0) cowatch_score,
      case when max(sort_order) over()=min(sort_order) over() then 1 else
        (max(sort_order) over()::float8-sort_order)/(max(sort_order) over()::float8-min(sort_order) over()) end editorial,
      row_number() over(partition by coalesce('g:'||season_group,'d:'||id::text)
        order by finished, season_number nulls last, created_at, id) season_rank
    from base b
  )
  select n.id,
    case when personal then (w->>'affinity')::float8*a + (w->>'cowatch')::float8*coalesce(cowatch_score,0)
      + (w->>'hot7d')::float8*coalesce(hot_score,0)
      + (w->>'freshness')::float8*fresh
      + (w->>'random')::float8*(case when p_seed is null then random()
          else abs(hashtextextended(p_seed || n.id::text, 0) % 1000000) / 1000000.0 end)
      + bonus
    else (w->>'general_hot7d')::float8*coalesce(hot_score,0) + (w->>'general_freshness')::float8*fresh
      + (w->>'general_editorial')::float8*editorial + bonus end,
    coalesce(lower(btrim(tags[1])), ''), outside,
    case when n.id=any(p_exclude) then 3
      when finished or watching or coalesce(skipped,false) then 2
      when shown then case when ever_skipped then 2 else 1 end else 0 end
  from normalized n where season_rank=1
    and (p_feed or not (finished or watching or coalesce(skipped,false)))
$$;

-- ------------------------------------------------------------------ 3. khám phá phim mới
-- UCB1 trên phản ứng tổng hợp trong feed (feed_signals của người còn bật gợi ý):
--   n = số người đã thấy phim trong feed, rate = số người đã mở / n, N = tổng n của các phim mới.
--   Phim chưa ai thấy được ưu tiên trước.
create function public._reco_explore() returns table(drama_id uuid, ucb double precision)
language sql stable security definer set search_path = '' as $$
  with w as (select public._reco_weights() w),
  fresh as (
    select d.id,
      count(s.user_id) filter (where s.shown_count > 0)::float8 n,
      count(s.user_id) filter (where s.open_count > 0)::float8 opens
    from public.dramas d cross join w left join public.feed_signals s on s.drama_id = d.id
    where d.is_published
      and coalesce(d.published_at, d.created_at) > now() - make_interval(days => round((w.w->>'explore_days')::numeric)::int)
    group by d.id
  ), total as (select greatest(sum(n), 1) n from fresh)
  select f.id, case when f.n = 0 then 1e6
    else least(f.opens / f.n, 1) + sqrt(2 * ln(t.n + 1) / f.n) end
  from fresh f cross join total t
$$;

-- ------------------------------------------------------------------ 2 + 3. xếp thứ tự
-- Tham lam theo tier rồi điểm. Mỗi vị trí:
--   vị trí khám phá (j % explore_every = 3): phim mới có UCB cao nhất trong tier tốt nhất, nếu có;
--   còn lại: điểm × max(sàn, decay^k), k = số lần thẻ chính trong diversity_window vị trí trước;
--   vị trí chia hết cho 5 ưu tiên phim ngoài top-3 thẻ yêu thích.
create or replace function public._reco_rank(p_include_adult boolean, p_feed boolean, p_exclude uuid[], p_limit int)
returns table(drama_id uuid, ord int)
language plpgsql volatile security definer set search_path = '' as $$
declare
  w jsonb := public._reco_weights();
  v_decay float8 := (w->>'diversity_decay')::float8;
  v_floor float8 := (w->>'diversity_floor')::float8;
  v_window int := greatest(round((w->>'diversity_window')::numeric)::int, 0);
  v_every int := greatest(round((w->>'explore_every')::numeric)::int, 0);
  ids uuid[]; tags text[]; outside boolean[]; tiers int[]; scores float8[]; ucbs float8[];
  picked text[] := '{}';
  used boolean[]; n int; i int; j int; k int; pick int; best_tier int; max_tier int;
  want_outside boolean; eff float8; best_eff float8; best_k int; pass int; m int; lo int;
begin
  select array_agg(c.id order by c.tier, c.score desc, c.id), array_agg(c.main_tag order by c.tier, c.score desc, c.id),
    array_agg(c.outside_top order by c.tier, c.score desc, c.id), array_agg(c.tier order by c.tier, c.score desc, c.id),
    array_agg(greatest(c.score, 0) order by c.tier, c.score desc, c.id),
    array_agg(e.ucb order by c.tier, c.score desc, c.id)
    into ids, tags, outside, tiers, scores, ucbs
    from public._reco_candidates(p_include_adult, p_feed, p_exclude) c
    left join public._reco_explore() e on e.drama_id = c.id;
  n := coalesce(cardinality(ids), 0); used := array_fill(false, array[n]);
  if n = 0 then return; end if;
  max_tier := case when tiers[1] < 2 then 1 when tiers[1] = 2 then 2 else 3 end;
  for j in 1..least(greatest(coalesce(p_limit, 10), 1), 50) loop
    pick := null; best_tier := null;
    for i in 1..n loop
      if tiers[i] > max_tier then exit; end if;
      if not used[i] then best_tier := tiers[i]; exit; end if;
    end loop;
    if best_tier is null then exit; end if;

    if v_every > 0 and j % v_every = least(3, v_every) then
      for i in 1..n loop
        if tiers[i] > best_tier then exit; end if;
        if not used[i] and tiers[i] = best_tier and ucbs[i] is not null
           and (pick is null or ucbs[i] > ucbs[pick]) then pick := i; end if;
      end loop;
    end if;

    want_outside := (j % 5 = 0);
    -- lượt 1: chỉ phim ngoài top-3 thẻ khi cần; lượt 2: mọi phim
    pass := case when want_outside then 1 else 2 end;
    while pick is null and pass <= 2 loop
      best_eff := null; best_k := null;
      lo := greatest(cardinality(picked) - v_window + 1, 1);
      for i in 1..n loop
        if tiers[i] > best_tier then exit; end if;
        if used[i] or tiers[i] <> best_tier or (pass = 1 and not outside[i]) then continue; end if;
        -- trong một tier điểm giảm dần: điểm gốc thấp hơn điểm hiệu dụng tốt nhất thì không thể thắng
        if best_eff is not null and scores[i] < best_eff then exit; end if;
        k := 0;
        for m in lo..cardinality(picked) loop
          if picked[m] = tags[i] then k := k + 1; end if;
        end loop;
        eff := scores[i] * greatest(v_floor, power(v_decay, k));
        -- hòa điểm (ví dụ người mới) thì ưu tiên thẻ chính ít lặp hơn
        if best_eff is null or eff > best_eff or (eff = best_eff and k < best_k) then
          pick := i; best_eff := eff; best_k := k;
        end if;
      end loop;
      pass := pass + 1;
    end loop;
    if pick is null then exit; end if;
    -- Không lặp p_exclude trong cùng trang còn phim chưa tải: trang ngắn trước khi quay vòng.
    if tiers[pick] = 3 and j > 1 and exists(select 1 from unnest(tiers) t where t < 3) then exit; end if;
    used[pick] := true; picked := picked || tags[pick];
    drama_id := ids[pick]; ord := j; return next;
  end loop;
end $$;

revoke all on function public.refresh_drama_cowatch(), public._ensure_drama_cowatch(), public._reco_explore(),
  public._reco_rank(boolean,boolean,uuid[],int), public._reco_candidates(boolean,boolean,uuid[],text),
  public._related_dramas(uuid,int,boolean,boolean), public._rank_weights(), public._reco_weights()
  from public, anon, authenticated;
grant execute on function public.refresh_drama_cowatch() to service_role;

select public.refresh_drama_cowatch();
