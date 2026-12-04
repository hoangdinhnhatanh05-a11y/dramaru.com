-- Sửa: trang chủ / danh mục / phim liên quan trả lỗi 400 «DELETE requires a WHERE clause».
--
-- PostgREST nạp pg-safeupdate cho mọi request: DELETE/UPDATE không có WHERE bị chặn, kể cả bên trong
-- hàm security definer. refresh_drama_rank_stats() và refresh_drama_cowatch() xóa sạch bảng rồi tính
-- lại, nên khi bản cũ quá hạn (10 phút / 6 giờ) và một RPC danh sách tự gọi tính lại, cả RPC đó lỗi.
-- Qua psql (migration, refresh-reco.sh, test) không có safeupdate nên lỗi không lộ ra.
-- Thân hàm giữ nguyên, chỉ thêm `where true` / `where id` (bảng state chỉ có một dòng id = true).

create or replace function public.refresh_drama_rank_stats() returns void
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
  delete from public.drama_rank_stats where true;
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
  update public.drama_rank_state set refreshed_at = now() where id;
end $$;

create or replace function public.refresh_drama_cowatch() returns void
language plpgsql security definer set search_path = '' as $$
declare
  w jsonb := public._rank_weights();
  v_min int := round((w->>'cowatch_min')::numeric)::int;
  v_since timestamptz := now() - make_interval(days => round((w->>'cowatch_window_days')::numeric)::int);
begin
  delete from public.drama_cowatch where true;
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
  update public.drama_cowatch_state set refreshed_at = now() where id;
end $$;
