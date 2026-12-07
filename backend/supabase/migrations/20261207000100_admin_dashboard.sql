-- Admin Dashboard: system performance/latency histograms, daily episode watch-time stats,
-- and MFA-protected (is_admin() / aal2) analytics RPCs.
--
-- Privacy & security invariants:
--   * No user PII or raw client IP addresses are stored in telemetry tables.
--   * system_metric_hourly uses a strict allowlist and fixed 16-bucket log histograms,
--     bounding table size regardless of request volume (auto-pruned after 90 days).
--   * episode_daily_stats stores only anonymous daily aggregates (no user_id).
--   * All admin_dashboard_* RPCs require public.is_admin() (admin_users + JWT aal = 'aal2').
--   * Every DELETE/UPDATE includes an explicit WHERE clause for PostgREST pg-safeupdate.

-- ------------------------------------------------------------------ 1. analytics indexes

create index if not exists episode_views_last_at_idx
  on public.episode_views (last_at desc);
create index if not exists episode_views_episode_idx
  on public.episode_views (episode_id);
create index if not exists unlocks_created_idx
  on public.unlocks (created_at desc);
create index if not exists payment_orders_paid_idx
  on public.payment_orders (paid_at desc) where status = 'paid';
create index if not exists payment_orders_created_idx
  on public.payment_orders (created_at desc);
create index if not exists coin_transactions_unlock_idx
  on public.coin_transactions (ref, created_at desc) where reason = 'unlock';

-- ------------------------------------------------------------------ 2. metric & stats tables

create table public.system_metric_hourly (
  bucket_hour timestamptz not null,
  source      text not null check (source in ('edge', 'web_rpc', 'web_video', 'probe')),
  name        text not null check (char_length(name) between 1 and 64 and name ~ '^[a-z0-9_.:/-]+$'),
  total_count bigint not null default 0 check (total_count >= 0),
  error_count bigint not null default 0 check (error_count >= 0),
  sum_ms      double precision not null default 0 check (sum_ms >= 0),
  max_ms      integer not null default 0 check (max_ms >= 0),
  -- 16 upper bounds (ms): 25, 50, 100, 200, 350, 500, 750, 1000, 1500, 2500, 4000, 7000, 10000, 20000, 60000, +Inf
  hist        bigint[] not null check (coalesce(array_length(hist, 1), 0) = 16),
  updated_at  timestamptz not null default now(),
  primary key (bucket_hour, source, name)
);
create index system_metric_hourly_source_idx
  on public.system_metric_hourly (source, bucket_hour desc);
alter table public.system_metric_hourly enable row level security;
revoke all on public.system_metric_hourly from public, anon, authenticated;
grant select on public.system_metric_hourly to service_role;

-- Ephemeral per-minute rate limit buckets for anonymous/client metric ingestion (pruned > 10m).
create table public.client_metric_rate (
  bucket_minute timestamptz not null,
  scope         text not null check (char_length(scope) between 1 and 48),
  events        integer not null default 0 check (events >= 0),
  watch_seconds integer not null default 0 check (watch_seconds >= 0),
  primary key (bucket_minute, scope)
);
alter table public.client_metric_rate enable row level security;
revoke all on public.client_metric_rate from public, anon, authenticated;

-- Anonymous daily episode aggregates: captures registered progress deltas across iOS/Android/Web
-- plus bounded web guest playback seconds without storing per-guest history.
create table public.episode_daily_stats (
  episode_id          uuid not null references public.episodes(id) on delete cascade,
  drama_id            uuid not null references public.dramas(id) on delete cascade,
  day                 date not null,
  plays               bigint not null default 0 check (plays >= 0),
  registered_viewers  bigint not null default 0 check (registered_viewers >= 0),
  guest_viewers       bigint not null default 0 check (guest_viewers >= 0),
  watch_seconds       bigint not null default 0 check (watch_seconds >= 0),
  guest_watch_seconds bigint not null default 0 check (guest_watch_seconds >= 0),
  completions         bigint not null default 0 check (completions >= 0),
  primary key (episode_id, day)
);
create index episode_daily_stats_drama_day_idx
  on public.episode_daily_stats (drama_id, day);
create index episode_daily_stats_day_idx
  on public.episode_daily_stats (day);
alter table public.episode_daily_stats enable row level security;
revoke all on public.episode_daily_stats from public, anon, authenticated;
grant select on public.episode_daily_stats to service_role;

-- One-time backfill from existing episode_views so historical charts/tables are immediately populated.
-- Going forward, _upsert_episode_view adds only positive max_position_seconds deltas and newly
-- completed episodes, avoiding double-counting against these backfilled totals.
insert into public.episode_daily_stats (
  episode_id, drama_id, day, plays, registered_viewers, watch_seconds, completions
)
select
  v.episode_id,
  v.drama_id,
  (v.last_at at time zone 'UTC')::date as day,
  count(*) filter (where v.last_play_counted_on is not null),
  count(*),
  coalesce(sum(floor(v.max_position_seconds))::bigint, 0),
  count(*) filter (where v.completed)
from public.episode_views v
group by v.episode_id, v.drama_id, (v.last_at at time zone 'UTC')::date
on conflict (episode_id, day) do nothing;

-- ------------------------------------------------------------------ 3. keep daily episode stats updated

create or replace function public._upsert_episode_view(
  uid uuid, episode public.episodes, p_position_seconds int)
returns numeric language plpgsql security definer set search_path = '' as $$
declare
  v_pos      numeric := least(greatest(coalesce(p_position_seconds, 0), 0), 86400,
    coalesce(nullif(greatest(episode.duration_seconds, 0), 0), 86400));
  v_done     boolean := coalesce(episode.duration_seconds > 0 and
    (v_pos >= episode.duration_seconds * .9 or v_pos >= episode.duration_seconds - 5), false);
  v_old_pos  numeric;
  v_old_done boolean;
  v_had_row  boolean := false;
  v_new_pos  numeric;
  v_new_done boolean;
  v_inserted boolean;
  v_delta    bigint;
  v_day      date := (now() at time zone 'UTC')::date;
begin
  select v.max_position_seconds, v.completed
    into v_old_pos, v_old_done
  from public.episode_views v
  where v.user_id = uid and v.episode_id = episode.id
  for update;
  v_had_row := found;

  -- Runs BEFORE episode_daily_stats so registered_account_only trigger still rejects guests cleanly.
  insert into public.episode_views(user_id, episode_id, drama_id, max_position_seconds, completed)
    values(uid, episode.id, episode.drama_id, v_pos, v_done)
  on conflict(user_id, episode_id) do update set
    max_position_seconds = least(greatest(public.episode_views.max_position_seconds, excluded.max_position_seconds),
      86400, coalesce(nullif(greatest(episode.duration_seconds, 0), 0), 86400)),
    completed = public.episode_views.completed or excluded.completed,
    last_at = now()
  returning max_position_seconds, completed, (xmax = 0)
    into v_new_pos, v_new_done, v_inserted;

  if v_had_row then
    v_delta := greatest(0, floor(v_new_pos)::bigint - floor(coalesce(v_old_pos, 0))::bigint);
    v_done := v_new_done and not coalesce(v_old_done, false);
  elsif v_inserted then
    v_delta := greatest(0, floor(v_new_pos)::bigint);
    v_done := v_new_done;
  else
    -- Concurrent first insert race: skip delta to avoid double-counting.
    v_delta := 0;
    v_done := false;
  end if;

  if v_delta > 0 or v_done then
    insert into public.episode_daily_stats(episode_id, drama_id, day, watch_seconds, completions)
      values(episode.id, episode.drama_id, v_day, v_delta, v_done::int)
    on conflict(episode_id, day) do update set
      watch_seconds = public.episode_daily_stats.watch_seconds + excluded.watch_seconds,
      completions = public.episode_daily_stats.completions + excluded.completions;
  end if;

  return v_pos;
end $$;
revoke all on function public._upsert_episode_view(uuid, public.episodes, int) from public, anon, authenticated;

create or replace function public.record_play(p_episode_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid   uuid := public._require_user();
  v_drama uuid;
  v_day   date := (now() at time zone 'UTC')::date;
  v_first boolean;
  v_guest boolean;
begin
  select e.drama_id into v_drama from public.episodes e join public.dramas d on d.id = e.drama_id
    where e.id = p_episode_id and d.is_published;
  if not found then return; end if;
  v_guest := not public._is_registered_user(v_uid);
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
    on conflict(drama_id, day) do update set
      plays = public.drama_daily_plays.plays + 1,
      viewers = public.drama_daily_plays.viewers + excluded.viewers,
      weighted_viewers = public.drama_daily_plays.weighted_viewers + excluded.weighted_viewers;

  insert into public.episode_daily_stats(
    episode_id, drama_id, day, plays, registered_viewers, guest_viewers
  )
    values(p_episode_id, v_drama, v_day, 1, (not v_guest)::int, v_guest::int)
    on conflict(episode_id, day) do update set
      plays = public.episode_daily_stats.plays + 1,
      registered_viewers = public.episode_daily_stats.registered_viewers + excluded.registered_viewers,
      guest_viewers = public.episode_daily_stats.guest_viewers + excluded.guest_viewers;
end $$;
revoke all on function public.record_play(uuid) from public, anon;
grant execute on function public.record_play(uuid) to authenticated;

-- ------------------------------------------------------------------ 4. histogram helpers

create or replace function public._latency_bucket_index(p_ms integer) returns integer
language sql immutable set search_path = '' as $$
  select case
    when p_ms <= 25 then 1
    when p_ms <= 50 then 2
    when p_ms <= 100 then 3
    when p_ms <= 200 then 4
    when p_ms <= 350 then 5
    when p_ms <= 500 then 6
    when p_ms <= 750 then 7
    when p_ms <= 1000 then 8
    when p_ms <= 1500 then 9
    when p_ms <= 2500 then 10
    when p_ms <= 4000 then 11
    when p_ms <= 7000 then 12
    when p_ms <= 10000 then 13
    when p_ms <= 20000 then 14
    when p_ms <= 60000 then 15
    else 16
  end
$$;

create or replace function public._hist_single(p_ms integer) returns bigint[]
language plpgsql immutable set search_path = '' as $$
declare
  v_hist bigint[] := array[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]::bigint[];
  v_idx  integer := public._latency_bucket_index(p_ms);
begin
  v_hist[v_idx] := 1;
  return v_hist;
end $$;

create or replace function public._hist_percentile(
  p_hist bigint[], p_q double precision, p_max_ms integer default null
) returns integer
language plpgsql immutable set search_path = '' as $$
declare
  v_bounds integer[] := array[25, 50, 100, 200, 350, 500, 750, 1000, 1500, 2500, 4000, 7000, 10000, 20000, 60000];
  v_total  bigint := 0;
  v_target double precision;
  v_cum    bigint := 0;
  v_cnt    bigint;
  v_lo     double precision;
  v_hi     double precision;
  v_est    integer;
  i        integer;
begin
  if p_hist is null or coalesce(array_length(p_hist, 1), 0) <> 16 then
    return null;
  end if;
  for i in 1..16 loop
    v_total := v_total + coalesce(p_hist[i], 0);
  end loop;
  if v_total <= 0 then
    return null;
  end if;
  v_target := greatest(0.0, least(1.0, p_q)) * v_total;
  for i in 1..16 loop
    v_cnt := coalesce(p_hist[i], 0);
    if v_cnt > 0 and v_cum + v_cnt >= v_target then
      v_lo := case when i = 1 then 0 else v_bounds[i - 1] end;
      v_hi := case
        when i <= 15 then v_bounds[i]
        else greatest(60000, coalesce(p_max_ms, 60000))
      end;
      if p_max_ms is not null and p_max_ms >= 0 then
        v_hi := least(v_hi, p_max_ms::double precision);
        v_lo := least(v_lo, v_hi);
      end if;
      v_est := round(v_lo + ((v_target - v_cum) / v_cnt) * (v_hi - v_lo))::integer;
      return greatest(0, v_est);
    end if;
    v_cum := v_cum + v_cnt;
  end loop;
  return coalesce(p_max_ms, 60000);
end $$;

revoke all on function public._latency_bucket_index(integer),
  public._hist_single(integer),
  public._hist_percentile(bigint[], double precision, integer)
  from public, anon, authenticated;

-- ------------------------------------------------------------------ 5. metric ingestion

create or replace function public._upsert_system_metric(
  p_source text, p_name text, p_duration_ms integer, p_is_error boolean default false
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_hour timestamptz := date_trunc('hour', now() at time zone 'UTC') at time zone 'UTC';
  v_ms   integer := least(greatest(coalesce(p_duration_ms, 0), 0), 600000);
  v_idx  integer := public._latency_bucket_index(v_ms);
  v_err  bigint := case when coalesce(p_is_error, false) then 1 else 0 end;
  v_init bigint[] := public._hist_single(v_ms);
begin
  insert into public.system_metric_hourly (
    bucket_hour, source, name, total_count, error_count, sum_ms, max_ms, hist, updated_at
  )
  values (v_hour, p_source, p_name, 1, v_err, v_ms, v_ms, v_init, now())
  on conflict (bucket_hour, source, name) do update set
    total_count = public.system_metric_hourly.total_count + 1,
    error_count = public.system_metric_hourly.error_count + v_err,
    sum_ms      = public.system_metric_hourly.sum_ms + v_ms,
    max_ms      = greatest(public.system_metric_hourly.max_ms, v_ms),
    hist        = array(
      select public.system_metric_hourly.hist[i] + case when i = v_idx then 1 else 0 end
      from generate_series(1, 16) as i
    ),
    updated_at  = now();

  -- Opportunistic 90-day retention cleanup.
  if random() < 0.005 then
    delete from public.system_metric_hourly
    where bucket_hour < now() - interval '90 days';
  end if;
end $$;
revoke all on function public._upsert_system_metric(text, text, integer, boolean)
  from public, anon, authenticated;

-- Internal Edge Function / probe ingestion (service_role only).
create or replace function public.record_system_metric(
  p_source text, p_name text, p_duration_ms integer, p_is_error boolean default false
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_source not in ('edge', 'probe') then
    return;
  end if;
  if p_name is null or p_name !~ '^[a-z0-9_.:/-]{1,64}$' then
    return;
  end if;
  perform public._upsert_system_metric(p_source, p_name, p_duration_ms, p_is_error);
end $$;

create or replace function public.record_system_metrics_batch(p_events jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_ev   jsonb;
  v_src  text;
  v_name text;
  v_ms   integer;
  v_err  boolean;
begin
  if jsonb_typeof(p_events) is distinct from 'array' then
    return;
  end if;
  for v_ev in select value from jsonb_array_elements(p_events) limit 50 loop
    v_src := v_ev->>'source';
    v_name := v_ev->>'name';
    if v_src not in ('edge', 'probe') or v_name is null or v_name !~ '^[a-z0-9_.:/-]{1,64}$' then
      continue;
    end if;
    begin
      v_ms := round((v_ev->>'duration_ms')::numeric)::integer;
    exception when others then
      continue;
    end;
    v_err := coalesce((v_ev->>'is_error')::boolean, false);
    perform public._upsert_system_metric(v_src, v_name, v_ms, v_err);
  end loop;
end $$;

revoke all on function public.record_system_metric(text, text, integer, boolean),
  public.record_system_metrics_batch(jsonb) from public, anon, authenticated;
grant execute on function public.record_system_metric(text, text, integer, boolean),
  public.record_system_metrics_batch(jsonb) to service_role;

-- Public web telemetry ingestion: strictly allowlisted metric names + rate limits, no PII stored.
create or replace function public.record_client_metrics(p_events jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_uid      uuid := auth.uid();
  v_reg      boolean := v_uid is not null and public._is_registered_user(v_uid);
  v_scope    text := case when v_uid is not null then 'u:' || v_uid::text else 'anon' end;
  v_minute   timestamptz := date_trunc('minute', now() at time zone 'UTC') at time zone 'UTC';
  v_day      date := (now() at time zone 'UTC')::date;
  v_limit    integer := case when v_uid is not null then 120 else 6000 end;
  v_wlimit   integer := case when v_uid is not null then 180 else 18000 end;
  v_cur_ev   integer;
  v_cur_sec  integer;
  v_count    integer;
  v_ev       jsonb;
  v_src      text;
  v_name     text;
  v_ms       integer;
  v_err      boolean;
  v_ep_id    uuid;
  v_drama_id uuid;
  v_sec      integer;
  v_rpc_allow text[] := array[
    'claim_daily_checkin', 'get_checkin_status', 'get_continue_watching',
    'get_drama_catalog', 'get_drama_channel', 'get_drama_genres',
    'get_drama_list', 'get_drama_progress', 'get_my_consents',
    'get_my_list', 'get_my_wallet', 'get_payment_order',
    'get_recommended_catalog', 'get_related_dramas', 'get_unlock_quote',
    'get_web_push_preferences', 'is_favorite', 'record_consent',
    'record_play', 'remove_web_push_subscription', 'save_progress',
    'save_web_push_subscription', 'search_dramas', 'submit_episode_report',
    'toggle_favorite', 'unlock_episodes_checked', 'other'
  ];
  v_vid_allow text[] := array[
    'startup_mp4', 'startup_hls', 'rebuffer', 'playback_error', 'hls_fatal', 'media_load'
  ];
begin
  if jsonb_typeof(p_events) is distinct from 'array' then
    return;
  end if;
  v_count := least(jsonb_array_length(p_events), 20);
  if v_count <= 0 then
    return;
  end if;

  insert into public.client_metric_rate(bucket_minute, scope, events, watch_seconds)
    values(v_minute, v_scope, v_count, 0)
  on conflict(bucket_minute, scope) do update set
    events = public.client_metric_rate.events + v_count
  returning events, watch_seconds into v_cur_ev, v_cur_sec;

  if v_cur_ev > v_limit then
    return;
  end if;

  if random() < 0.02 then
    delete from public.client_metric_rate where bucket_minute < now() - interval '10 minutes';
  end if;

  for v_ev in select value from jsonb_array_elements(p_events) limit 20 loop
    v_src := v_ev->>'source';
    if v_src = 'web_rpc' then
      v_name := lower(btrim(coalesce(v_ev->>'name', '')));
      if v_name = '' or v_name like 'admin_%' or v_name = 'record_client_metrics' then
        continue;
      end if;
      if not (v_name = any(v_rpc_allow)) then
        v_name := 'other';
      end if;
      begin
        v_ms := least(greatest(round((v_ev->>'duration_ms')::numeric)::integer, 0), 120000);
      exception when others then
        continue;
      end;
      v_err := coalesce((v_ev->>'is_error')::boolean, false);
      perform public._upsert_system_metric('web_rpc', v_name, v_ms, v_err);

    elsif v_src = 'web_video' then
      v_name := lower(btrim(coalesce(v_ev->>'name', '')));
      if not (v_name = any(v_vid_allow)) then
        continue;
      end if;
      begin
        v_ms := least(greatest(round((v_ev->>'duration_ms')::numeric)::integer, 0), 120000);
      exception when others then
        continue;
      end;
      v_err := coalesce((v_ev->>'is_error')::boolean, false);
      perform public._upsert_system_metric('web_video', v_name, v_ms, v_err);

    elsif v_src = 'web_guest_watch' then
      -- Registered users are already accounted for via _upsert_episode_view delta.
      if v_reg then
        continue;
      end if;
      begin
        v_ep_id := (v_ev->>'episode_id')::uuid;
        v_sec := round((v_ev->>'seconds')::numeric)::integer;
      exception when others then
        continue;
      end;
      if v_sec is null or v_sec < 1 or v_sec > 60 then
        continue;
      end if;
      if v_cur_sec + v_sec > v_wlimit then
        continue;
      end if;
      select e.drama_id into v_drama_id
      from public.episodes e join public.dramas d on d.id = e.drama_id
      where e.id = v_ep_id and d.is_published;
      if not found then
        continue;
      end if;
      update public.client_metric_rate
        set watch_seconds = watch_seconds + v_sec
      where bucket_minute = v_minute and scope = v_scope;
      v_cur_sec := v_cur_sec + v_sec;

      insert into public.episode_daily_stats(episode_id, drama_id, day, guest_watch_seconds)
        values(v_ep_id, v_drama_id, v_day, v_sec)
      on conflict(episode_id, day) do update set
        guest_watch_seconds = public.episode_daily_stats.guest_watch_seconds + excluded.guest_watch_seconds;
    end if;
  end loop;
end $$;

revoke all on function public.record_client_metrics(jsonb) from public;
grant execute on function public.record_client_metrics(jsonb) to anon, authenticated;

-- ------------------------------------------------------------------ 6. admin_dashboard_overview

create or replace function public.admin_dashboard_overview(p_days integer default 30)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_days       integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_today      date := (now() at time zone 'UTC')::date;
  v_start_day  date := v_today - (v_days - 1);
  v_prev_start date := v_start_day - v_days;
  v_prev_end   date := v_start_day - 1;
  v_since_ts   timestamptz := (v_start_day::timestamp at time zone 'UTC');
  v_prev_ts    timestamptz := (v_prev_start::timestamp at time zone 'UTC');
  v_users      jsonb;
  v_content    jsonb;
  v_revenue    jsonb;
  v_ops        jsonb;
  v_series     jsonb;
  v_products   jsonb;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  with reg_users as (
    select id, created_at, email_confirmed_at
    from auth.users
    where not is_anonymous and email_confirmed_at is not null and coalesce(email, '') <> ''
  ),
  active_reg_today as (
    select user_id from public.episode_views where last_at >= (v_today::timestamp at time zone 'UTC')
    union
    select user_id from public.watch_history where updated_at >= (v_today::timestamp at time zone 'UTC')
    union
    select user_id from public.daily_checkins where day = v_today
  ),
  active_reg_7d as (
    select user_id from public.episode_views where last_at >= now() - interval '7 days'
    union
    select user_id from public.watch_history where updated_at >= now() - interval '7 days'
    union
    select user_id from public.daily_checkins where day >= v_today - 6
  ),
  active_reg_30d as (
    select user_id from public.episode_views where last_at >= now() - interval '30 days'
    union
    select user_id from public.watch_history where updated_at >= now() - interval '30 days'
    union
    select user_id from public.daily_checkins where day >= v_today - 29
  ),
  active_guest_today as (
    select distinct user_id from public.guest_plays where day = v_today
  )
  select jsonb_build_object(
    'total_registered', (select count(*) from reg_users),
    'total_guests', (select count(*) from auth.users where is_anonymous or email_confirmed_at is null or coalesce(email, '') = ''),
    'new_registered', (select count(*) from reg_users where coalesce(email_confirmed_at, created_at) >= v_since_ts),
    'prev_new_registered', (select count(*) from reg_users where coalesce(email_confirmed_at, created_at) >= v_prev_ts and coalesce(email_confirmed_at, created_at) < v_since_ts),
    'dau_registered', (select count(*) from active_reg_today),
    'dau_guests', (select count(*) from active_guest_today),
    'dau', (select count(*) from active_reg_today) + (select count(*) from active_guest_today),
    'wau_registered', (select count(*) from active_reg_7d),
    'mau_registered', (select count(*) from active_reg_30d),
    'active_vip', (select count(*) from public.profiles p join reg_users r on r.id = p.id where p.vip_until > now()),
    'total_coins_balance', coalesce((select sum(p.coins)::bigint from public.profiles p join reg_users r on r.id = p.id), 0),
    'checkins_period', (select count(*) from public.daily_checkins where day >= v_start_day and day <= v_today),
    'push_subscribers', jsonb_build_object(
      'ios', (select count(*) from public.mobile_push_tokens where platform = 'ios'),
      'android', (select count(*) from public.mobile_push_tokens where platform = 'android'),
      'web', (select count(*) from public.web_push_subscriptions)
    )
  ) into v_users;

  with cur_plays as (
    select coalesce(sum(plays), 0)::bigint as plays,
           coalesce(sum(viewers), 0)::bigint as viewer_days
    from public.drama_daily_plays
    where day between v_start_day and v_today
  ),
  prev_plays as (
    select coalesce(sum(plays), 0)::bigint as plays,
           coalesce(sum(viewers), 0)::bigint as viewer_days
    from public.drama_daily_plays
    where day between v_prev_start and v_prev_end
  ),
  cur_ep as (
    select coalesce(sum(watch_seconds + guest_watch_seconds), 0)::bigint as watch_seconds,
           coalesce(sum(watch_seconds), 0)::bigint as reg_watch_seconds,
           coalesce(sum(guest_watch_seconds), 0)::bigint as guest_watch_seconds,
           coalesce(sum(completions), 0)::bigint as completions
    from public.episode_daily_stats
    where day between v_start_day and v_today
  ),
  prev_ep as (
    select coalesce(sum(watch_seconds + guest_watch_seconds), 0)::bigint as watch_seconds,
           coalesce(sum(completions), 0)::bigint as completions
    from public.episode_daily_stats
    where day between v_prev_start and v_prev_end
  ),
  ev_period as (
    select count(distinct user_id)::bigint as uniq_reg_viewers,
           count(*) filter (where max_position_seconds > 0 or completed)::bigint as started_rows,
           count(*) filter (where completed)::bigint as completed_rows
    from public.episode_views
    where last_at >= v_since_ts
  ),
  ev_all as (
    select coalesce(sum(floor(max_position_seconds))::bigint, 0) as reg_watch_all
    from public.episode_views
  ),
  guest_all as (
    select coalesce(sum(guest_watch_seconds), 0)::bigint as guest_watch_all
    from public.episode_daily_stats
  )
  select jsonb_build_object(
    'published_dramas', (select count(*) from public.dramas where is_published),
    'draft_dramas', (select count(*) from public.dramas where not is_published),
    'adult_dramas', (select count(*) from public.dramas where is_published and age_rating >= 18),
    'total_episodes', (select count(*) from public.episodes),
    'plays_period', cp.plays,
    'prev_plays_period', pp.plays,
    'viewer_days_period', cp.viewer_days,
    'prev_viewer_days_period', pp.viewer_days,
    'unique_registered_viewers_period', evp.uniq_reg_viewers,
    'watch_seconds_period', cep.watch_seconds,
    'prev_watch_seconds_period', pep.watch_seconds,
    'registered_watch_seconds_period', cep.reg_watch_seconds,
    'guest_watch_seconds_period', cep.guest_watch_seconds,
    'completions_period', cep.completions,
    'prev_completions_period', pep.completions,
    'avg_completion_rate', case when evp.started_rows > 0
      then round((evp.completed_rows::numeric / evp.started_rows) * 100, 1) else null end,
    'avg_watch_seconds_per_viewer', case when evp.uniq_reg_viewers > 0
      then round(cep.reg_watch_seconds::numeric / evp.uniq_reg_viewers, 0)::bigint else 0 end,
    'all_time_plays', coalesce((select sum(play_count)::bigint from public.dramas), 0),
    'all_time_watch_seconds', eva.reg_watch_all + ga.guest_watch_all
  ) into v_content
  from cur_plays cp, prev_plays pp, cur_ep cep, prev_ep pep, ev_period evp, ev_all eva, guest_all ga;

  with cur_paid as (
    select
      coalesce(sum(amount_kopecks), 0)::bigint as kopecks,
      count(*)::bigint as orders,
      coalesce(sum(amount_kopecks) filter (where product_snapshot->>'kind' = 'vip'), 0)::bigint as vip_kopecks,
      coalesce(sum(amount_kopecks) filter (where product_snapshot->>'kind' = 'coins'), 0)::bigint as coins_kopecks
    from public.payment_orders
    where status = 'paid' and coalesce(paid_at, updated_at, created_at) >= v_since_ts
  ),
  prev_paid as (
    select
      coalesce(sum(amount_kopecks), 0)::bigint as kopecks,
      count(*)::bigint as orders
    from public.payment_orders
    where status = 'paid'
      and coalesce(paid_at, updated_at, created_at) >= v_prev_ts
      and coalesce(paid_at, updated_at, created_at) < v_since_ts
  ),
  all_paid as (
    select coalesce(sum(amount_kopecks), 0)::bigint as kopecks, count(*)::bigint as orders
    from public.payment_orders where status = 'paid'
  ),
  ord_funnel as (
    select
      count(*)::bigint as created,
      count(*) filter (where status = 'paid')::bigint as paid,
      count(*) filter (where status in ('new', 'pending'))::bigint as pending,
      count(*) filter (where status = 'failed')::bigint as failed,
      count(*) filter (where status = 'canceled')::bigint as canceled,
      count(*) filter (where status = 'refunded')::bigint as refunded,
      count(*) filter (where status = 'review')::bigint as review
    from public.payment_orders
    where created_at >= v_since_ts
  ),
  iap as (
    select
      count(*) filter (where platform = 'ios')::bigint as ios,
      count(*) filter (where platform = 'android')::bigint as android,
      count(*) filter (where platform = 'dev')::bigint as dev
    from public.purchases
    where created_at >= v_since_ts
  )
  select jsonb_build_object(
    'paid_kopecks_period', cp.kopecks,
    'prev_paid_kopecks_period', pp.kopecks,
    'paid_orders_period', cp.orders,
    'prev_paid_orders_period', pp.orders,
    'vip_kopecks_period', cp.vip_kopecks,
    'coins_kopecks_period', cp.coins_kopecks,
    'all_time_paid_kopecks', ap.kopecks,
    'all_time_paid_orders', ap.orders,
    'conversion_orders', to_jsonb(ofn),
    'order_conversion_rate', case when ofn.created > 0
      then round((ofn.paid::numeric / ofn.created) * 100, 1) else null end,
    'iap_period', to_jsonb(iap),
    'unlocks_period', (select count(*) from public.unlocks where created_at >= v_since_ts),
    'prev_unlocks_period', (select count(*) from public.unlocks where created_at >= v_prev_ts and created_at < v_since_ts),
    'coins_spent_period', coalesce((select sum(-amount)::bigint from public.coin_transactions where amount < 0 and created_at >= v_since_ts), 0),
    'coins_granted_period', coalesce((select sum(amount)::bigint from public.coin_transactions where amount > 0 and created_at >= v_since_ts), 0)
  ) into v_revenue
  from cur_paid cp, prev_paid pp, all_paid ap, ord_funnel ofn, iap;

  select coalesce(jsonb_agg(to_jsonb(t) order by t.amount_kopecks desc, t.orders desc), '[]'::jsonb)
  into v_products
  from (
    select
      product_id,
      coalesce(nullif(product_snapshot->>'title', ''), product_id) as title,
      product_snapshot->>'kind' as kind,
      count(*)::bigint as orders,
      coalesce(sum(amount_kopecks), 0)::bigint as amount_kopecks
    from public.payment_orders
    where status = 'paid' and coalesce(paid_at, updated_at, created_at) >= v_since_ts
    group by product_id, product_snapshot->>'title', product_snapshot->>'kind'
    limit 10
  ) t;

  select jsonb_build_object(
    'reports_new', (select count(*) from public.episode_reports where status = 'new'),
    'reports_in_progress', (select count(*) from public.episode_reports where status = 'in_progress'),
    'reports_resolved_period', (select count(*) from public.episode_reports where status = 'resolved' and updated_at >= v_since_ts),
    'deletions_pending', (select count(*) from public.account_deletion_requests where status = 'pending'),
    'deletions_urgent', (select count(*) from public.account_deletion_requests where status = 'pending' and due_at <= now() + interval '3 days'),
    'deletions_done_period', (select count(*) from public.account_deletion_requests where status = 'done' and processed_at >= v_since_ts),
    'orders_review', (select count(*) from public.payment_orders where status = 'review'),
    'orders_pending_stale', (select count(*) from public.payment_orders where status in ('new', 'pending') and created_at < now() - interval '1 hour'),
    'maintenance_enabled', coalesce((select (value->>'enabled')::boolean from public.app_settings where key = 'maintenance'), false),
    'rank_refreshed_at', (select refreshed_at from public.drama_rank_state limit 1),
    'cowatch_refreshed_at', (select refreshed_at from public.drama_cowatch_state limit 1),
    'email_outbox', (
      select jsonb_build_object(
        'pending', count(*) filter (where status = 'pending'),
        'sending', count(*) filter (where status = 'sending'),
        'failed', count(*) filter (where status = 'failed'),
        'sent_24h', count(*) filter (where status = 'sent' and sent_at >= now() - interval '24 hours'),
        'avg_delivery_sec_24h', round(avg(extract(epoch from (sent_at - created_at))) filter (where status = 'sent' and sent_at >= now() - interval '24 hours')::numeric, 1),
        'oldest_pending_sec', round(max(extract(epoch from (now() - available_at))) filter (where status = 'pending' and available_at < now())::numeric, 0)
      ) from public.payment_email_outbox
    ),
    'mobile_push_jobs', (
      select jsonb_build_object(
        'pending', count(*) filter (where status = 'pending'),
        'sending', count(*) filter (where status = 'sending'),
        'failed_24h', count(*) filter (where status = 'failed' and created_at >= now() - interval '24 hours'),
        'sent_24h', count(*) filter (where status = 'sent' and sent_at >= now() - interval '24 hours'),
        'avg_delivery_sec_24h', round(avg(extract(epoch from (sent_at - available_at))) filter (where status = 'sent' and sent_at >= now() - interval '24 hours')::numeric, 1),
        'oldest_pending_sec', round(max(extract(epoch from (now() - available_at))) filter (where status = 'pending' and available_at < now())::numeric, 0)
      ) from public.mobile_push_jobs
    ),
    'web_push_jobs', (
      select jsonb_build_object(
        'pending', count(*) filter (where status = 'pending'),
        'sending', count(*) filter (where status = 'sending'),
        'failed_24h', count(*) filter (where status = 'failed' and created_at >= now() - interval '24 hours'),
        'sent_24h', count(*) filter (where status = 'sent' and sent_at >= now() - interval '24 hours'),
        'avg_delivery_sec_24h', round(avg(extract(epoch from (sent_at - available_at))) filter (where status = 'sent' and sent_at >= now() - interval '24 hours')::numeric, 1),
        'oldest_pending_sec', round(max(extract(epoch from (now() - available_at))) filter (where status = 'pending' and available_at < now())::numeric, 0)
      ) from public.web_push_jobs
    )
  ) into v_ops;

  with days as (
    select generate_series(v_start_day, v_today, interval '1 day')::date as day
  ),
  dp as (
    select day, sum(plays)::bigint as plays, sum(viewers)::bigint as viewers
    from public.drama_daily_plays
    where day between v_start_day and v_today
    group by day
  ),
  ep as (
    select day,
           sum(watch_seconds + guest_watch_seconds)::bigint as watch_seconds,
           sum(completions)::bigint as completions
    from public.episode_daily_stats
    where day between v_start_day and v_today
    group by day
  ),
  nu as (
    select (coalesce(email_confirmed_at, created_at) at time zone 'UTC')::date as day,
           count(*)::bigint as new_users
    from auth.users
    where not is_anonymous and email_confirmed_at is not null and coalesce(email, '') <> ''
      and coalesce(email_confirmed_at, created_at) >= v_since_ts
    group by 1
  ),
  po as (
    select (coalesce(paid_at, updated_at, created_at) at time zone 'UTC')::date as day,
           sum(amount_kopecks)::bigint as paid_kopecks,
           count(*)::bigint as paid_orders
    from public.payment_orders
    where status = 'paid' and coalesce(paid_at, updated_at, created_at) >= v_since_ts
    group by 1
  ),
  ul as (
    select (created_at at time zone 'UTC')::date as day, count(*)::bigint as unlocks
    from public.unlocks
    where created_at >= v_since_ts
    group by 1
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'day', to_char(d.day, 'YYYY-MM-DD'),
    'plays', coalesce(dp.plays, 0),
    'viewers', coalesce(dp.viewers, 0),
    'watch_seconds', coalesce(ep.watch_seconds, 0),
    'completions', coalesce(ep.completions, 0),
    'new_users', coalesce(nu.new_users, 0),
    'paid_kopecks', coalesce(po.paid_kopecks, 0),
    'paid_orders', coalesce(po.paid_orders, 0),
    'unlocks', coalesce(ul.unlocks, 0)
  ) order by d.day), '[]'::jsonb)
  into v_series
  from days d
    left join dp using (day)
    left join ep using (day)
    left join nu using (day)
    left join po using (day)
    left join ul using (day);

  return jsonb_build_object(
    'period_days', v_days,
    'generated_at', now(),
    'users', v_users,
    'content', v_content,
    'revenue', v_revenue,
    'revenue_by_product', v_products,
    'operations', v_ops,
    'daily_series', v_series
  );
end $$;

-- ------------------------------------------------------------------ 7. admin_dashboard_system

create or replace function public.admin_dashboard_system(p_hours integer default 24)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_hours       integer := least(greatest(coalesce(p_hours, 24), 1), 2160);
  v_since       timestamptz := date_trunc('hour', (now() - make_interval(hours => v_hours - 1)) at time zone 'UTC') at time zone 'UTC';
  v_step_hours  integer := case when v_hours <= 48 then 1 when v_hours <= 240 then 6 else 24 end;
  v_db          jsonb;
  v_tables      jsonb;
  v_slow        jsonb;
  v_pss_reg     regclass;
  v_lat_summary jsonb;
  v_lat_source  jsonb;
  v_lat_series  jsonb;
  v_workers     jsonb;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'version', current_setting('server_version'),
    'size_bytes', pg_database_size(current_database()),
    'uptime_seconds', floor(extract(epoch from now() - pg_postmaster_start_time()))::bigint,
    'connections', (
      select jsonb_build_object(
        'active', count(*) filter (where state = 'active'),
        'idle', count(*) filter (where state = 'idle'),
        'idle_in_tx', count(*) filter (where state in ('idle in transaction', 'idle in transaction (aborted)')),
        'waiting', count(*) filter (where wait_event_type is not null and state = 'active' and pid <> pg_backend_pid()),
        'total', count(*),
        'max_connections', current_setting('max_connections')::integer
      ) from pg_stat_activity where datname = current_database()
    ),
    'longest_query_ms', coalesce((
      select max(round(extract(epoch from now() - query_start) * 1000))::bigint
      from pg_stat_activity
      where datname = current_database() and state = 'active' and pid <> pg_backend_pid() and query_start is not null
    ), 0),
    'cache_hit_ratio', round(
      (d.blks_hit::numeric / nullif(d.blks_hit + d.blks_read, 0)) * 100, 2
    ),
    'xact_commit', d.xact_commit,
    'xact_rollback', d.xact_rollback,
    'rollback_ratio', round(
      (d.xact_rollback::numeric / nullif(d.xact_commit + d.xact_rollback, 0)) * 100, 2
    ),
    'deadlocks', d.deadlocks,
    'temp_files', d.temp_files,
    'temp_bytes', d.temp_bytes,
    'tup_returned', d.tup_returned,
    'tup_fetched', d.tup_fetched,
    'stats_reset', d.stats_reset
  ) into v_db
  from pg_stat_database d
  where d.datname = current_database();

  select coalesce(jsonb_agg(to_jsonb(t) order by t.total_bytes desc), '[]'::jsonb)
  into v_tables
  from (
    select
      relname as table_name,
      n_live_tup as est_rows,
      n_dead_tup as dead_rows,
      pg_total_relation_size(relid) as total_bytes,
      seq_scan,
      idx_scan,
      round((idx_scan::numeric / nullif(seq_scan + idx_scan, 0)) * 100, 1) as idx_ratio,
      last_autovacuum
    from pg_stat_user_tables
    where schemaname = 'public'
    order by pg_total_relation_size(relid) desc
    limit 12
  ) t;

  -- pg_stat_statements is optional; probe safely without failing if disabled or restricted.
  v_pss_reg := coalesce(
    to_regclass('extensions.pg_stat_statements'),
    to_regclass('public.pg_stat_statements')
  );
  if v_pss_reg is not null then
    begin
      execute format($q$
        select jsonb_build_object(
          'available', true,
          'items', coalesce(jsonb_agg(to_jsonb(s) order by s.mean_ms desc), '[]'::jsonb)
        )
        from (
          select
            left(regexp_replace(btrim(query), '\s+', ' ', 'g'), 160) as query_preview,
            calls,
            round(mean_exec_time::numeric, 2) as mean_ms,
            round(max_exec_time::numeric, 2) as max_ms,
            round(min_exec_time::numeric, 2) as min_ms,
            round(total_exec_time::numeric, 1) as total_ms,
            round((rows::numeric / nullif(calls, 0)), 1) as rows_per_call,
            round((shared_blks_hit::numeric / nullif(shared_blks_hit + shared_blks_read, 0)) * 100, 1) as shared_hit_ratio
          from %s
          where dbid = (select oid from pg_database where datname = current_database())
            and calls > 0
            and query not ilike '%%pg_stat_statements%%'
            and query not ilike '%%pg_authid%%'
            and query not ilike '%%admin_set_cdn_settings%%'
            and query not ilike '%%set_config%%'
          order by mean_exec_time desc
          limit 12
        ) s
      $q$, v_pss_reg) into v_slow;
    exception when others then
      v_slow := jsonb_build_object('available', false, 'reason', sqlstate, 'items', '[]'::jsonb);
    end;
  else
    v_slow := jsonb_build_object('available', false, 'reason', 'NOT_INSTALLED', 'items', '[]'::jsonb);
  end if;

  with merged as (
    select
      m.source,
      m.name,
      sum(m.total_count)::bigint as total_count,
      sum(m.error_count)::bigint as error_count,
      sum(m.sum_ms) as sum_ms,
      max(m.max_ms) as max_ms,
      array(
        select coalesce(sum(m2.hist[i]), 0)::bigint
        from generate_series(1, 16) as i
        left join public.system_metric_hourly m2
          on m2.source = m.source and m2.name = m.name and m2.bucket_hour >= v_since
        group by i
        order by i
      ) as hist
    from public.system_metric_hourly m
    where m.bucket_hour >= v_since
    group by m.source, m.name
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'source', source,
    'name', name,
    'total_count', total_count,
    'error_count', error_count,
    'error_rate', round((error_count::numeric / nullif(total_count, 0)) * 100, 2),
    'avg_ms', round((sum_ms / nullif(total_count, 0))::numeric, 1),
    'p50_ms', public._hist_percentile(hist, 0.50, max_ms),
    'p95_ms', public._hist_percentile(hist, 0.95, max_ms),
    'p99_ms', public._hist_percentile(hist, 0.99, max_ms),
    'max_ms', max_ms
  ) order by source, public._hist_percentile(hist, 0.95, max_ms) desc nulls last, total_count desc), '[]'::jsonb)
  into v_lat_summary
  from merged;

  with by_src as (
    select
      m.source,
      sum(m.total_count)::bigint as total_count,
      sum(m.error_count)::bigint as error_count,
      sum(m.sum_ms) as sum_ms,
      max(m.max_ms) as max_ms,
      array(
        select coalesce(sum(m2.hist[i]), 0)::bigint
        from generate_series(1, 16) as i
        left join public.system_metric_hourly m2
          on m2.source = m.source and m2.bucket_hour >= v_since
        group by i
        order by i
      ) as hist
    from public.system_metric_hourly m
    where m.bucket_hour >= v_since
    group by m.source
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'source', source,
    'total_count', total_count,
    'error_count', error_count,
    'error_rate', round((error_count::numeric / nullif(total_count, 0)) * 100, 2),
    'avg_ms', round((sum_ms / nullif(total_count, 0))::numeric, 1),
    'p50_ms', public._hist_percentile(hist, 0.50, max_ms),
    'p95_ms', public._hist_percentile(hist, 0.95, max_ms),
    'p99_ms', public._hist_percentile(hist, 0.99, max_ms),
    'max_ms', max_ms
  ) order by source), '[]'::jsonb)
  into v_lat_source
  from by_src;

  with raw_buckets as (
    select
      to_timestamp(
        floor(extract(epoch from m.bucket_hour) / (v_step_hours * 3600)) * (v_step_hours * 3600)
      ) at time zone 'UTC' as bucket_utc,
      m.source,
      m.total_count,
      m.error_count,
      m.sum_ms,
      m.max_ms,
      m.hist
    from public.system_metric_hourly m
    where m.bucket_hour >= v_since
  ),
  slots as (
    select (
      to_timestamp(
        floor(extract(epoch from gs) / (v_step_hours * 3600)) * (v_step_hours * 3600)
      ) at time zone 'UTC'
    ) as bucket_utc
    from generate_series(
      v_since,
      date_trunc('hour', now() at time zone 'UTC') at time zone 'UTC',
      make_interval(hours => v_step_hours)
    ) as gs
    group by 1
  ),
  per_slot as (
    select
      s.bucket_utc,
      coalesce(sum(r.total_count), 0)::bigint as total_count,
      coalesce(sum(r.error_count), 0)::bigint as error_count,
      coalesce(sum(r.sum_ms), 0) as sum_ms,
      max(r.max_ms) as max_ms,
      (select array_agg(coalesce(x.c, 0)::bigint order by x.i) from (
        select i, sum(r2.hist[i]) as c from generate_series(1, 16) i
        left join raw_buckets r2 on r2.bucket_utc = s.bucket_utc
        group by i
      ) x) as all_hist,
      max(r.max_ms) filter (where r.source = 'edge') as edge_max,
      (select array_agg(coalesce(x.c, 0)::bigint order by x.i) from (
        select i, sum(r2.hist[i]) as c from generate_series(1, 16) i
        left join raw_buckets r2 on r2.bucket_utc = s.bucket_utc and r2.source = 'edge'
        group by i
      ) x) as edge_hist,
      max(r.max_ms) filter (where r.source = 'web_rpc') as rpc_max,
      (select array_agg(coalesce(x.c, 0)::bigint order by x.i) from (
        select i, sum(r2.hist[i]) as c from generate_series(1, 16) i
        left join raw_buckets r2 on r2.bucket_utc = s.bucket_utc and r2.source = 'web_rpc'
        group by i
      ) x) as rpc_hist,
      max(r.max_ms) filter (where r.source = 'web_video') as vid_max,
      (select array_agg(coalesce(x.c, 0)::bigint order by x.i) from (
        select i, sum(r2.hist[i]) as c from generate_series(1, 16) i
        left join raw_buckets r2 on r2.bucket_utc = s.bucket_utc and r2.source = 'web_video'
        group by i
      ) x) as vid_hist,
      max(r.max_ms) filter (where r.source = 'probe') as probe_max,
      (select array_agg(coalesce(x.c, 0)::bigint order by x.i) from (
        select i, sum(r2.hist[i]) as c from generate_series(1, 16) i
        left join raw_buckets r2 on r2.bucket_utc = s.bucket_utc and r2.source = 'probe'
        group by i
      ) x) as probe_hist
    from slots s
    left join raw_buckets r on r.bucket_utc = s.bucket_utc
    group by s.bucket_utc
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'bucket', to_char(bucket_utc, 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
    'total_count', total_count,
    'error_count', error_count,
    'avg_ms', case when total_count > 0 then round((sum_ms / total_count)::numeric, 1) else null end,
    'p50_ms', public._hist_percentile(all_hist, 0.50, max_ms),
    'p95_ms', public._hist_percentile(all_hist, 0.95, max_ms),
    'edge_p95_ms', public._hist_percentile(edge_hist, 0.95, edge_max),
    'rpc_p95_ms', public._hist_percentile(rpc_hist, 0.95, rpc_max),
    'video_p95_ms', public._hist_percentile(vid_hist, 0.95, vid_max),
    'probe_p95_ms', public._hist_percentile(probe_hist, 0.95, probe_max)
  ) order by bucket_utc), '[]'::jsonb)
  into v_lat_series
  from per_slot;

  select jsonb_build_object(
    'email_outbox', (
      select jsonb_build_object(
        'pending', count(*) filter (where status = 'pending'),
        'sending', count(*) filter (where status = 'sending'),
        'failed', count(*) filter (where status = 'failed' and created_at >= v_since),
        'sent', count(*) filter (where status = 'sent' and sent_at >= v_since),
        'avg_sec', round(avg(extract(epoch from (sent_at - created_at))) filter (where status = 'sent' and sent_at >= v_since)::numeric, 1),
        'p95_sec', round((percentile_cont(0.95) within group (order by extract(epoch from (sent_at - created_at))) filter (where status = 'sent' and sent_at >= v_since))::numeric, 1),
        'oldest_pending_sec', round(max(extract(epoch from (now() - available_at))) filter (where status = 'pending' and available_at < now())::numeric, 0)
      ) from public.payment_email_outbox
    ),
    'mobile_push', (
      select jsonb_build_object(
        'pending', count(*) filter (where status = 'pending'),
        'sending', count(*) filter (where status = 'sending'),
        'failed', count(*) filter (where status = 'failed' and created_at >= v_since),
        'sent', count(*) filter (where status = 'sent' and sent_at >= v_since),
        'avg_sec', round(avg(extract(epoch from (sent_at - available_at))) filter (where status = 'sent' and sent_at >= v_since)::numeric, 1),
        'p95_sec', round((percentile_cont(0.95) within group (order by extract(epoch from (sent_at - available_at))) filter (where status = 'sent' and sent_at >= v_since))::numeric, 1),
        'oldest_pending_sec', round(max(extract(epoch from (now() - available_at))) filter (where status = 'pending' and available_at < now())::numeric, 0)
      ) from public.mobile_push_jobs
    ),
    'web_push', (
      select jsonb_build_object(
        'pending', count(*) filter (where status = 'pending'),
        'sending', count(*) filter (where status = 'sending'),
        'failed', count(*) filter (where status = 'failed' and created_at >= v_since),
        'sent', count(*) filter (where status = 'sent' and sent_at >= v_since),
        'avg_sec', round(avg(extract(epoch from (sent_at - available_at))) filter (where status = 'sent' and sent_at >= v_since)::numeric, 1),
        'p95_sec', round((percentile_cont(0.95) within group (order by extract(epoch from (sent_at - available_at))) filter (where status = 'sent' and sent_at >= v_since))::numeric, 1),
        'oldest_pending_sec', round(max(extract(epoch from (now() - available_at))) filter (where status = 'pending' and available_at < now())::numeric, 0)
      ) from public.web_push_jobs
    ),
    'rank_refreshed_at', (select refreshed_at from public.drama_rank_state limit 1),
    'cowatch_refreshed_at', (select refreshed_at from public.drama_cowatch_state limit 1)
  ) into v_workers;

  return jsonb_build_object(
    'window_hours', v_hours,
    'step_hours', v_step_hours,
    'generated_at', now(),
    'database', v_db,
    'top_tables', v_tables,
    'slow_queries', v_slow,
    'latency_by_source', v_lat_source,
    'latency_summary', v_lat_summary,
    'latency_series', v_lat_series,
    'workers', v_workers
  );
end $$;

-- ------------------------------------------------------------------ 8. admin_dashboard_dramas

create or replace function public.admin_dashboard_dramas(
  p_days   integer default 30,
  p_sort   text default 'watch_seconds',
  p_dir    text default 'desc',
  p_search text default '',
  p_status text default 'all',
  p_limit  integer default 50,
  p_offset integer default 0
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_days      integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_today     date := (now() at time zone 'UTC')::date;
  v_start_day date := v_today - (v_days - 1);
  v_since_ts  timestamptz := (v_start_day::timestamp at time zone 'UTC');
  v_sort      text := lower(btrim(coalesce(p_sort, 'watch_seconds')));
  v_dir       text := case when lower(btrim(coalesce(p_dir, 'desc'))) = 'asc' then 'asc' else 'desc' end;
  v_search    text := lower(btrim(coalesce(p_search, '')));
  v_status    text := lower(btrim(coalesce(p_status, 'all')));
  v_limit     integer := least(greatest(coalesce(p_limit, 50), 1), 200);
  v_offset    integer := greatest(coalesce(p_offset, 0), 0);
  v_order_col text;
  v_total     bigint;
  v_items     jsonb;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  if v_status not in ('all', 'published', 'draft') then
    raise exception 'BAD_STATUS' using errcode = '22023';
  end if;

  v_order_col := case v_sort
    when 'watch_seconds' then 'watch_seconds_period'
    when 'plays' then 'plays_period'
    when 'plays_all_time' then 'plays_all_time'
    when 'viewers' then 'viewers_period'
    when 'unique_viewers' then 'unique_registered_viewers_period'
    when 'completion_rate' then 'completion_rate'
    when 'retention_rate' then 'retention_rate'
    when 'trend' then 'trend_score'
    when 'top' then 'top_score'
    when 'unlocks' then 'unlocks_period'
    when 'coins' then 'coins_earned_period'
    when 'favorites' then 'favorites_count'
    when 'reports' then 'open_reports'
    when 'title' then 'title'
    when 'published_at' then 'published_at'
    else null
  end;
  if v_order_col is null then
    raise exception 'BAD_SORT' using errcode = '22023';
  end if;

  select count(*) into v_total
  from public.dramas d
  where (v_status = 'all' or (v_status = 'published' and d.is_published) or (v_status = 'draft' and not d.is_published))
    and (v_search = '' or strpos(lower(d.title), v_search) > 0);

  execute format($q$
    with filtered as (
      select d.id, d.title, d.is_published, coalesce(d.published_at, d.created_at) as published_at,
             d.age_rating, d.tags, d.free_episodes, d.episode_price, d.play_count as plays_all_time
      from public.dramas d
      where ($1 = 'all' or ($1 = 'published' and d.is_published) or ($1 = 'draft' and not d.is_published))
        and ($2 = '' or strpos(lower(d.title), $2) > 0)
    ),
    ep_meta as (
      select e.drama_id,
             count(*)::integer as episode_count,
             coalesce(sum(greatest(coalesce(e.duration_seconds, 0), 0)), 0)::bigint as total_duration_seconds
      from public.episodes e
      join filtered f on f.id = e.drama_id
      group by e.drama_id
    ),
    dp as (
      select p.drama_id,
             sum(p.plays)::bigint as plays_period,
             sum(p.viewers)::bigint as viewers_period
      from public.drama_daily_plays p
      join filtered f on f.id = p.drama_id
      where p.day between $3 and $4
      group by p.drama_id
    ),
    eds as (
      select s.drama_id,
             sum(s.watch_seconds + s.guest_watch_seconds)::bigint as watch_seconds_period,
             sum(s.watch_seconds)::bigint as reg_watch_seconds_period,
             sum(s.guest_watch_seconds)::bigint as guest_watch_seconds_period,
             sum(s.completions)::bigint as completions_period
      from public.episode_daily_stats s
      join filtered f on f.id = s.drama_id
      where s.day between $3 and $4
      group by s.drama_id
    ),
    eds_guest_all as (
      select s.drama_id, sum(s.guest_watch_seconds)::bigint as guest_watch_all
      from public.episode_daily_stats s
      join filtered f on f.id = s.drama_id
      group by s.drama_id
    ),
    ev as (
      select v.drama_id,
             count(distinct v.user_id) filter (where v.last_at >= $5)::bigint as unique_reg_period,
             count(distinct v.user_id)::bigint as unique_reg_all,
             coalesce(sum(floor(v.max_position_seconds))::bigint, 0) as reg_watch_all,
             count(*) filter (where v.last_at >= $5 and (v.max_position_seconds > 0 or v.completed))::bigint as started_period,
             count(*) filter (where v.last_at >= $5 and v.completed)::bigint as completed_period
      from public.episode_views v
      join filtered f on f.id = v.drama_id
      group by v.drama_id
    ),
    fs as (
      select s.drama_id,
             sum(s.shown_count)::bigint as feed_shown,
             sum(s.open_count)::bigint as feed_open,
             sum(s.skip_count)::bigint as feed_skip
      from public.feed_signals s
      join filtered f on f.id = s.drama_id
      group by s.drama_id
    ),
    fav as (
      select fv.drama_id, count(*)::bigint as favorites_count
      from public.favorites fv
      join filtered f on f.id = fv.drama_id
      group by fv.drama_id
    ),
    ul as (
      select e.drama_id,
             count(*) filter (where u.created_at >= $5)::bigint as unlocks_period,
             count(*)::bigint as unlocks_all_time
      from public.unlocks u
      join public.episodes e on e.id = u.episode_id
      join filtered f on f.id = e.drama_id
      group by e.drama_id
    ),
    ct as (
      select f.id as drama_id,
             coalesce(sum(-c.amount) filter (where c.created_at >= $5), 0)::bigint as coins_period,
             coalesce(sum(-c.amount), 0)::bigint as coins_all_time
      from public.coin_transactions c
      join filtered f on c.ref = f.id::text
      where c.reason = 'unlock' and c.amount < 0
      group by f.id
    ),
    rp as (
      select r.drama_id,
             count(*) filter (where r.status in ('new', 'in_progress'))::bigint as open_reports
      from public.episode_reports r
      join filtered f on f.id = r.drama_id
      group by r.drama_id
    ),
    rows as (
      select
        f.id,
        f.title,
        f.is_published,
        f.published_at,
        f.age_rating,
        f.tags,
        f.free_episodes,
        f.episode_price,
        coalesce(em.episode_count, 0) as episode_count,
        coalesce(em.total_duration_seconds, 0) as total_duration_seconds,
        coalesce(dp.plays_period, 0) as plays_period,
        f.plays_all_time,
        coalesce(dp.viewers_period, 0) as viewers_period,
        coalesce(ev.unique_reg_period, 0) as unique_registered_viewers_period,
        coalesce(ev.unique_reg_all, 0) as unique_registered_viewers_all_time,
        coalesce(eds.watch_seconds_period, 0) as watch_seconds_period,
        coalesce(eds.guest_watch_seconds_period, 0) as guest_watch_seconds_period,
        coalesce(ev.reg_watch_all, 0) + coalesce(ega.guest_watch_all, 0) as watch_seconds_all_time,
        case when coalesce(ev.unique_reg_period, 0) > 0
          then round(coalesce(eds.reg_watch_seconds_period, 0)::numeric / ev.unique_reg_period, 0)::bigint
          else 0 end as avg_watch_seconds_per_viewer,
        coalesce(eds.completions_period, 0) as completions_period,
        case when coalesce(ev.started_period, 0) > 0
          then round((ev.completed_period::numeric / ev.started_period) * 100, 1)
          else null end as completion_rate,
        coalesce(rs.viewers, 0) as retention_viewers,
        coalesce(rs.retained, 0) as retention_retained,
        case when coalesce(rs.viewers, 0) > 0
          then round((rs.retained::numeric / rs.viewers) * 100, 1)
          else null end as retention_rate,
        round(coalesce(rs.trend, 0)::numeric, 2) as trend_score,
        round(coalesce(rs.top, 0)::numeric, 3) as top_score,
        coalesce(fs.feed_shown, 0) as feed_shown,
        coalesce(fs.feed_open, 0) as feed_open,
        coalesce(fs.feed_skip, 0) as feed_skip,
        case when coalesce(fs.feed_shown, 0) > 0
          then round((fs.feed_open::numeric / fs.feed_shown) * 100, 1) else null end as feed_ctr,
        case when coalesce(fs.feed_shown, 0) > 0
          then round((fs.feed_skip::numeric / fs.feed_shown) * 100, 1) else null end as feed_skip_rate,
        coalesce(fav.favorites_count, 0) as favorites_count,
        coalesce(ul.unlocks_period, 0) as unlocks_period,
        coalesce(ul.unlocks_all_time, 0) as unlocks_all_time,
        coalesce(ct.coins_period, 0) as coins_earned_period,
        coalesce(ct.coins_all_time, 0) as coins_earned_all_time,
        coalesce(rp.open_reports, 0) as open_reports
      from filtered f
        left join ep_meta em on em.drama_id = f.id
        left join dp on dp.drama_id = f.id
        left join eds on eds.drama_id = f.id
        left join eds_guest_all ega on ega.drama_id = f.id
        left join ev on ev.drama_id = f.id
        left join public.drama_rank_stats rs on rs.drama_id = f.id
        left join fs on fs.drama_id = f.id
        left join fav on fav.drama_id = f.id
        left join ul on ul.drama_id = f.id
        left join ct on ct.drama_id = f.id
        left join rp on rp.drama_id = f.id
    ),
    paged as (
      select *, row_number() over (order by %I %s nulls last, plays_all_time desc, title asc) as _rn
      from rows
      order by _rn
      limit $6 offset $7
    )
    select coalesce(jsonb_agg(to_jsonb(paged) - '_rn' order by _rn), '[]'::jsonb) from paged
  $q$, v_order_col, v_dir)
  using v_status, v_search, v_start_day, v_today, v_since_ts, v_limit, v_offset
  into v_items;

  return jsonb_build_object(
    'period_days', v_days,
    'total', v_total,
    'limit', v_limit,
    'offset', v_offset,
    'items', v_items
  );
end $$;

-- ------------------------------------------------------------------ 9. admin_dashboard_episodes

create or replace function public.admin_dashboard_episodes(
  p_drama_id uuid,
  p_days     integer default 30
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_days      integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_today     date := (now() at time zone 'UTC')::date;
  v_start_day date := v_today - (v_days - 1);
  v_since_ts  timestamptz := (v_start_day::timestamp at time zone 'UTC');
  v_drama     jsonb;
  v_series    jsonb;
  v_episodes  jsonb;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'id', d.id,
    'title', d.title,
    'is_published', d.is_published,
    'published_at', coalesce(d.published_at, d.created_at),
    'age_rating', d.age_rating,
    'free_episodes', d.free_episodes,
    'episode_price', d.episode_price,
    'plays_all_time', d.play_count,
    'episode_count', (select count(*)::integer from public.episodes e where e.drama_id = d.id),
    'total_duration_seconds', coalesce((select sum(greatest(coalesce(e.duration_seconds, 0), 0))::bigint from public.episodes e where e.drama_id = d.id), 0)
  ) into v_drama
  from public.dramas d
  where d.id = p_drama_id;

  if v_drama is null then
    raise exception 'DRAMA_NOT_FOUND' using errcode = 'P0002';
  end if;

  with days as (
    select generate_series(v_start_day, v_today, interval '1 day')::date as day
  ),
  dp as (
    select day, plays, viewers
    from public.drama_daily_plays
    where drama_id = p_drama_id and day between v_start_day and v_today
  ),
  ep as (
    select day,
           sum(watch_seconds + guest_watch_seconds)::bigint as watch_seconds,
           sum(completions)::bigint as completions
    from public.episode_daily_stats
    where drama_id = p_drama_id and day between v_start_day and v_today
    group by day
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'day', to_char(d.day, 'YYYY-MM-DD'),
    'plays', coalesce(dp.plays, 0),
    'viewers', coalesce(dp.viewers, 0),
    'watch_seconds', coalesce(ep.watch_seconds, 0),
    'completions', coalesce(ep.completions, 0)
  ) order by d.day), '[]'::jsonb)
  into v_series
  from days d
    left join dp using (day)
    left join ep using (day);

  with ep_base as (
    select e.id, e.episode_number, e.title,
           greatest(coalesce(e.duration_seconds, 0), 0) as duration_seconds,
           e.play_count as plays_all_time,
           e.like_count,
           e.episode_number <= (v_drama->>'free_episodes')::integer as is_free
    from public.episodes e
    where e.drama_id = p_drama_id
  ),
  eds_p as (
    select s.episode_id,
           sum(s.plays)::bigint as plays_period,
           sum(s.registered_viewers)::bigint as reg_viewers_period,
           sum(s.guest_viewers)::bigint as guest_viewers_period,
           sum(s.watch_seconds + s.guest_watch_seconds)::bigint as watch_seconds_period,
           sum(s.guest_watch_seconds)::bigint as guest_watch_seconds_period,
           sum(s.completions)::bigint as completions_period
    from public.episode_daily_stats s
    where s.drama_id = p_drama_id and s.day between v_start_day and v_today
    group by s.episode_id
  ),
  eds_all as (
    select s.episode_id, sum(s.guest_watch_seconds)::bigint as guest_watch_all
    from public.episode_daily_stats s
    where s.drama_id = p_drama_id
    group by s.episode_id
  ),
  ev as (
    select v.episode_id,
           count(*)::bigint as uniq_reg_all,
           count(*) filter (where v.last_at >= v_since_ts)::bigint as uniq_reg_period,
           coalesce(sum(floor(v.max_position_seconds))::bigint, 0) as reg_watch_all,
           avg(v.max_position_seconds) filter (where v.max_position_seconds > 0 or v.completed) as avg_pos_all,
           avg(v.max_position_seconds) filter (where v.last_at >= v_since_ts and (v.max_position_seconds > 0 or v.completed)) as avg_pos_period,
           count(*) filter (where v.max_position_seconds > 0 or v.completed)::bigint as started_all,
           count(*) filter (where v.completed)::bigint as completed_all,
           count(*) filter (where v.last_at >= v_since_ts and (v.max_position_seconds > 0 or v.completed))::bigint as started_period,
           count(*) filter (where v.last_at >= v_since_ts and v.completed)::bigint as completed_period
    from public.episode_views v
    where v.drama_id = p_drama_id
    group by v.episode_id
  ),
  ul as (
    select u.episode_id,
           count(*) filter (where u.created_at >= v_since_ts)::bigint as unlocks_period,
           count(*)::bigint as unlocks_all_time
    from public.unlocks u
    join ep_base e on e.id = u.episode_id
    group by u.episode_id
  ),
  rp as (
    select r.episode_id,
           count(*) filter (where r.status in ('new', 'in_progress'))::bigint as open_reports,
           count(*)::bigint as total_reports
    from public.episode_reports r
    where r.drama_id = p_drama_id and r.episode_id is not null
    group by r.episode_id
  ),
  ep1 as (
    select
      greatest(
        coalesce((select ev.uniq_reg_all from ep_base b left join ev on ev.episode_id = b.id where b.episode_number = 1 limit 1), 0),
        0
      ) as base_reg_all,
      greatest(
        coalesce((select b.plays_all_time from ep_base b where b.episode_number = 1 limit 1), 0),
        0
      ) as base_plays_all,
      greatest(
        coalesce((select coalesce(eds_p.plays_period, 0) from ep_base b left join eds_p on eds_p.episode_id = b.id where b.episode_number = 1 limit 1), 0),
        0
      ) as base_plays_period
  )
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', b.id,
    'episode_number', b.episode_number,
    'title', b.title,
    'is_free', b.is_free,
    'duration_seconds', round(b.duration_seconds::numeric, 1),
    'like_count', b.like_count,
    'plays_period', coalesce(ep.plays_period, 0),
    'plays_all_time', b.plays_all_time,
    'registered_viewers_period', coalesce(ev.uniq_reg_period, 0),
    'guest_viewers_period', coalesce(ep.guest_viewers_period, 0),
    'unique_registered_viewers_all_time', coalesce(ev.uniq_reg_all, 0),
    'watch_seconds_period', coalesce(ep.watch_seconds_period, 0),
    'guest_watch_seconds_period', coalesce(ep.guest_watch_seconds_period, 0),
    'watch_seconds_all_time', coalesce(ev.reg_watch_all, 0) + coalesce(ea.guest_watch_all, 0),
    'avg_position_seconds', round(coalesce(ev.avg_pos_period, ev.avg_pos_all, 0)::numeric, 1),
    'avg_watch_pct', case when b.duration_seconds > 0 and coalesce(ev.avg_pos_period, ev.avg_pos_all) is not null
      then least(100.0, round((coalesce(ev.avg_pos_period, ev.avg_pos_all)::numeric / b.duration_seconds) * 100, 1))
      else null end,
    'completions_period', coalesce(ep.completions_period, 0),
    'completions_all_time', coalesce(ev.completed_all, 0),
    'completion_rate', case
      when coalesce(ev.started_period, 0) > 0 then round((ev.completed_period::numeric / ev.started_period) * 100, 1)
      when coalesce(ev.started_all, 0) > 0 then round((ev.completed_all::numeric / ev.started_all) * 100, 1)
      else null end,
    'retention_vs_ep1', case
      when ep1.base_plays_period > 0 then least(100.0, round((coalesce(ep.plays_period, 0)::numeric / ep1.base_plays_period) * 100, 1))
      when ep1.base_reg_all > 0 then least(100.0, round((coalesce(ev.uniq_reg_all, 0)::numeric / ep1.base_reg_all) * 100, 1))
      when ep1.base_plays_all > 0 then least(100.0, round((b.plays_all_time::numeric / ep1.base_plays_all) * 100, 1))
      else null end,
    'unlocks_period', coalesce(ul.unlocks_period, 0),
    'unlocks_all_time', coalesce(ul.unlocks_all_time, 0),
    'open_reports', coalesce(rp.open_reports, 0),
    'total_reports', coalesce(rp.total_reports, 0)
  ) order by b.episode_number), '[]'::jsonb)
  into v_episodes
  from ep_base b
    cross join ep1
    left join eds_p ep on ep.episode_id = b.id
    left join eds_all ea on ea.episode_id = b.id
    left join ev on ev.episode_id = b.id
    left join ul on ul.episode_id = b.id
    left join rp on rp.episode_id = b.id;

  return jsonb_build_object(
    'period_days', v_days,
    'drama', v_drama,
    'daily_series', v_series,
    'episodes', v_episodes
  );
end $$;

-- ------------------------------------------------------------------ 10. grants

revoke all on function public.admin_dashboard_overview(integer),
  public.admin_dashboard_system(integer),
  public.admin_dashboard_dramas(integer, text, text, text, text, integer, integer),
  public.admin_dashboard_episodes(uuid, integer)
  from public, anon;

grant execute on function public.admin_dashboard_overview(integer),
  public.admin_dashboard_system(integer),
  public.admin_dashboard_dramas(integer, text, text, text, text, integer, integer),
  public.admin_dashboard_episodes(uuid, integer)
  to authenticated;
