-- Admin Dashboard verification (migration 20261207000100_admin_dashboard.sql).
-- Run on the LOCAL database inside BEGIN/ROLLBACK so fixtures leave no trace:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/admin-dashboard.sql

create or replace function pg_temp.as_user(id uuid, aal text) returns void
language plpgsql as $$ begin
  perform set_config('request.jwt.claim.sub', coalesce(id::text, ''), true);
  perform set_config('request.jwt.claims',
    case when id is null then '' else json_build_object('sub', id, 'aal', aal)::text end, true);
end $$;

create or replace function pg_temp.fails_with(statement text, want text) returns boolean
language plpgsql as $$ begin
  execute statement;
  return false;
exception when others then
  return sqlerrm = want;
end $$;

do $$
declare
  v_admin   uuid := gen_random_uuid();
  v_member  uuid := gen_random_uuid();
  v_guest   uuid := gen_random_uuid();
  v_drama   uuid;
  v_ep1     uuid;
  v_ep2     uuid;
  v_ov      jsonb;
  v_sys     jsonb;
  v_dramas  jsonb;
  v_eps     jsonb;
  v_ws      bigint;
  v_gws     bigint;
  v_comp    bigint;
  v_p50     integer;
  v_p95     integer;
  v_hist    bigint[];
begin
  -- 1. Function privilege invariants
  assert not has_function_privilege('anon', 'public.admin_dashboard_overview(integer)', 'EXECUTE');
  assert not has_function_privilege('anon', 'public.admin_dashboard_system(integer)', 'EXECUTE');
  assert not has_function_privilege('anon', 'public.admin_dashboard_dramas(integer,text,text,text,text,integer,integer)', 'EXECUTE');
  assert not has_function_privilege('anon', 'public.admin_dashboard_episodes(uuid,integer)', 'EXECUTE');
  assert not has_function_privilege('anon', 'public.record_system_metric(text,text,integer,boolean)', 'EXECUTE');
  assert not has_function_privilege('authenticated', 'public.record_system_metric(text,text,integer,boolean)', 'EXECUTE');
  assert has_function_privilege('service_role', 'public.record_system_metric(text,text,integer,boolean)', 'EXECUTE');
  assert has_function_privilege('anon', 'public.record_client_metrics(jsonb)', 'EXECUTE');
  assert has_function_privilege('authenticated', 'public.record_client_metrics(jsonb)', 'EXECUTE');

  -- 2. Seed test accounts + drama + 2 episodes (ep 1 free, ep 2 paid)
  insert into auth.users(id, email, is_anonymous, email_confirmed_at) values
    (v_admin,  v_admin  || '@example.invalid', false, now()),
    (v_member, v_member || '@example.invalid', false, now()),
    (v_guest,  null,                           true,  null);
  insert into public.admin_users(user_id) values (v_admin);

  insert into public.dramas(title, description, free_episodes, episode_price, is_published)
    values ('__dash_test_drama__', 'test', 1, 15, true)
    returning id into v_drama;
  insert into public.episodes(drama_id, episode_number, title, video_url, duration_seconds)
    values (v_drama, 1, 'Ep 1', 'https://example.invalid/1.mp4', 100) returning id into v_ep1;
  insert into public.episodes(drama_id, episode_number, title, video_url, duration_seconds)
    values (v_drama, 2, 'Ep 2', 'https://example.invalid/2.mp4', 100) returning id into v_ep2;

  -- 3. MFA / admin authorization checks
  perform pg_temp.as_user(v_admin, 'aal1');
  assert pg_temp.fails_with('select public.admin_dashboard_overview(30)', 'FORBIDDEN'), 'overview blocked at aal1';
  assert pg_temp.fails_with('select public.admin_dashboard_system(24)', 'FORBIDDEN'), 'system blocked at aal1';
  assert pg_temp.fails_with('select public.admin_dashboard_dramas()', 'FORBIDDEN'), 'dramas blocked at aal1';
  assert pg_temp.fails_with(format('select public.admin_dashboard_episodes(%L::uuid, 30)', v_drama), 'FORBIDDEN'), 'episodes blocked at aal1';

  perform pg_temp.as_user(v_member, 'aal2');
  assert pg_temp.fails_with('select public.admin_dashboard_overview(30)', 'FORBIDDEN'), 'member refused at aal2';

  -- 4. Watch-time delta tracking (no double counting on repeated/backward progress)
  perform pg_temp.as_user(v_member, 'aal1');
  perform public.record_play(v_ep1);
  perform public.record_play(v_ep1); -- same day dedup
  perform public.save_progress(v_drama, 1, 30);
  perform public.save_progress(v_drama, 1, 60);
  perform public.save_progress(v_drama, 1, 20); -- backward seek adds 0
  perform public.save_progress(v_drama, 1, 95); -- completes (>= 90%)
  perform public.save_progress(v_drama, 1, 98); -- already completed, adds +3s only

  select watch_seconds, completions into v_ws, v_comp
  from public.episode_daily_stats
  where episode_id = v_ep1 and day = (now() at time zone 'UTC')::date;
  assert v_ws = 98, format('expected 98 watch_seconds, got %s', v_ws);
  assert v_comp = 1, format('expected 1 completion, got %s', v_comp);

  -- Registered user web_guest_watch must be ignored (prevents double counting)
  perform public.record_client_metrics(jsonb_build_array(
    jsonb_build_object('source', 'web_guest_watch', 'episode_id', v_ep1, 'seconds', 40),
    jsonb_build_object('source', 'web_rpc', 'name', 'get_drama_list', 'duration_ms', 85, 'is_error', false),
    jsonb_build_object('source', 'web_rpc', 'name', 'admin_list_dramas', 'duration_ms', 12, 'is_error', false),
    jsonb_build_object('source', 'web_rpc', 'name', 'unlisted_arbitrary_name', 'duration_ms', 150, 'is_error', true),
    jsonb_build_object('source', 'web_video', 'name', 'startup_hls', 'duration_ms', 640, 'is_error', false)
  ));
  select guest_watch_seconds into v_gws from public.episode_daily_stats
    where episode_id = v_ep1 and day = (now() at time zone 'UTC')::date;
  assert v_gws = 0, 'registered user must not increment guest_watch_seconds';

  -- Guest user can record play + guest_watch_seconds
  perform pg_temp.as_user(v_guest, 'aal1');
  perform public.record_play(v_ep1);
  perform public.record_client_metrics(jsonb_build_array(
    jsonb_build_object('source', 'web_guest_watch', 'episode_id', v_ep1, 'seconds', 25)
  ));
  select guest_watch_seconds into v_gws from public.episode_daily_stats
    where episode_id = v_ep1 and day = (now() at time zone 'UTC')::date;
  assert v_gws = 25, format('expected 25 guest_watch_seconds, got %s', v_gws);

  -- Verify admin_* RPC name was dropped and unknown name bucketed into "other"
  assert not exists (select 1 from public.system_metric_hourly where source = 'web_rpc' and name = 'admin_list_dramas');
  assert exists (select 1 from public.system_metric_hourly where source = 'web_rpc' and name = 'other' and error_count >= 1);

  -- 5. System metric ingestion & histogram percentile clamping
  perform public.record_system_metric('edge', 'hls', 42, false);
  perform public.record_system_metric('edge', 'hls', 180, false);
  perform public.record_system_metric('edge', 'hls', 420, true);
  v_hist := array[0, 1, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]::bigint[];
  v_p50 := public._hist_percentile(v_hist, 0.50, 420);
  v_p95 := public._hist_percentile(v_hist, 0.95, 420);
  assert v_p50 between 100 and 200, format('unexpected p50 %s', v_p50);
  assert v_p95 <= 420, format('p95 %s exceeded max_ms 420', v_p95);

  -- 6. Admin RPC responses at aal2
  perform pg_temp.as_user(v_admin, 'aal2');
  v_ov := public.admin_dashboard_overview(7);
  assert (v_ov->>'period_days')::int = 7;
  assert jsonb_array_length(v_ov->'daily_series') = 7, 'daily_series fills all 7 days';
  assert (v_ov->'content'->>'watch_seconds_period')::bigint >= 123;

  v_sys := public.admin_dashboard_system(6);
  assert (v_sys->>'window_hours')::int = 6;
  assert (v_sys->'database'->>'size_bytes')::bigint > 0;
  assert exists (
    select 1 from jsonb_array_elements(v_sys->'latency_summary') el
    where el->>'source' = 'edge' and el->>'name' = 'hls'
  ), 'edge/hls appears in latency_summary';

  v_dramas := public.admin_dashboard_dramas(30, 'watch_seconds', 'desc', '__dash_test_drama__', 'published', 10, 0);
  assert (v_dramas->>'total')::int = 1;
  assert (v_dramas->'items'->0->>'watch_seconds_period')::bigint = 123;
  assert (v_dramas->'items'->0->>'plays_period')::bigint = 2;
  assert pg_temp.fails_with('select public.admin_dashboard_dramas(30, ''drop_table'')', 'BAD_SORT');
  assert pg_temp.fails_with('select public.admin_dashboard_dramas(30, ''plays'', ''desc'', '''', ''bogus'')', 'BAD_STATUS');

  v_eps := public.admin_dashboard_episodes(v_drama, 30);
  assert jsonb_array_length(v_eps->'episodes') = 2;
  assert (v_eps->'episodes'->0->>'is_free')::boolean = true;
  assert (v_eps->'episodes'->1->>'is_free')::boolean = false;
  assert (v_eps->'episodes'->0->>'retention_vs_ep1')::numeric = 100.0;
  assert pg_temp.fails_with(format('select public.admin_dashboard_episodes(%L::uuid, 30)', gen_random_uuid()), 'DRAMA_NOT_FOUND');
end $$;
\echo 'PASS: admin dashboard MFA, watch-time deltas, guest isolation, allowlisted latency histograms, and RPC queries verified.'
