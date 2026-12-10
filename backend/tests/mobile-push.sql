-- Run after all migrations inside a transaction; the runner must ROLLBACK.
-- Covers mobile_push_tokens, multi-stage continue reminders, recommendations,
-- 18+ lock-screen title masking, iOS 18+ exclusion, and admin MFA push campaigns.
create function pg_temp.assert_true(ok boolean, label text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'FAIL: %', label; end if; end $$;

do $$
declare
  u uuid := gen_random_uuid();
  guest uuid := gen_random_uuid();
  admin_id uuid := gen_random_uuid();
  d_norm uuid := gen_random_uuid();
  d_adult uuid := gen_random_uuid();
  ios_tok text := repeat('ab', 32);
  and_tok text := 'fcm_token_' || repeat('Z', 40);
  day_zone text;
  prefs jsonb;
  jobs jsonb;
  camp jsonb;
  tid uuid;
begin
  perform pg_temp.assert_true(not has_table_privilege('authenticated', 'public.mobile_push_tokens', 'SELECT'), 'tokens private');
  perform pg_temp.assert_true(not has_table_privilege('authenticated', 'public.mobile_push_jobs', 'SELECT'), 'mobile queue private');
  perform pg_temp.assert_true(not has_function_privilege('authenticated', 'public.claim_mobile_push_jobs(integer,text[])', 'EXECUTE'), 'clients cannot claim mobile jobs');
  perform pg_temp.assert_true(has_function_privilege('service_role', 'public.claim_mobile_push_jobs(integer,text[])', 'EXECUTE'), 'worker can claim mobile jobs');

  insert into auth.users(id, email, email_confirmed_at, is_anonymous) values
    (u, u || '@example.invalid', now(), false),
    (guest, null, null, true),
    (admin_id, admin_id || '@example.invalid', now(), false);
  insert into public.admin_users(user_id) values (admin_id);

  select name into day_zone from pg_timezone_names
   where (now() at time zone name)::time between time '11:00' and time '19:00' limit 1;

  -- Guest can register an iOS token; include_adult is forced false on iOS.
  perform set_config('request.jwt.claim.sub', guest::text, true);
  prefs := public.save_mobile_push_token('ios', upper(ios_tok), 'sandbox', true, true, true, true, '20:00', day_zone)::jsonb;
  perform pg_temp.assert_true(prefs->>'include_adult' = 'false', 'iOS forces include_adult=false');
  perform pg_temp.assert_true(prefs->>'recommendations_enabled' = 'true', 'recommendations enabled');
  tid := (prefs->>'id')::uuid;

  -- Upgrading same physical device from guest to registered user drops old queued jobs.
  perform public.request_mobile_push_test('ios', ios_tok);
  perform set_config('request.jwt.claim.sub', u::text, true);
  perform public.save_mobile_push_token('ios', ios_tok, 'production', true, true, true, false, '20:00', day_zone);
  perform pg_temp.assert_true(not exists(select 1 from public.mobile_push_jobs where token_id = tid), 'old guest jobs dropped on device rebind');

  -- Android token with include_adult = true.
  perform public.save_mobile_push_token('android', and_tok, 'production', true, true, true, true, '20:00', day_zone);

  insert into public.dramas(id, title, is_published, age_rating) values
    (d_norm, 'Секрет миллиардера', true, 16),
    (d_adult, 'Взрослая тайна', true, 18);
  insert into public.episodes(drama_id, episode_number, video_url, duration_seconds) values
    (d_norm, 1, 'https://example.invalid/1.mp4', 60),
    (d_norm, 2, 'https://example.invalid/2.mp4', 60),
    (d_adult, 1, 'https://example.invalid/a1.mp4', 60),
    (d_adult, 2, 'https://example.invalid/a2.mp4', 60);

  -- 18+ watch reminder: iOS excluded, Android title stripped!
  insert into public.watch_history(user_id, drama_id, episode_number, position_seconds, updated_at)
  values (u, d_adult, 1, 15, now() - interval '26 hours');
  perform public.enqueue_mobile_push_reminders();
  perform pg_temp.assert_true(
    not exists(select 1 from public.mobile_push_jobs j join public.mobile_push_tokens t on t.id = j.token_id
                where t.platform = 'ios' and j.kind = 'continue'),
    'iOS excluded from 18+ continue reminders'
  );
  perform pg_temp.assert_true(
    exists(select 1 from public.mobile_push_jobs j join public.mobile_push_tokens t on t.id = j.token_id
            where t.platform = 'android' and j.kind = 'continue'
              and (j.context->>'is_adult') = 'true' and (j.context->>'title') is null),
    '18+ title stripped from queued continue job'
  );

  -- Normal 16+ watch reminder includes title & stage.
  delete from public.mobile_push_jobs where token_id in (select id from public.mobile_push_tokens where user_id = u);
  delete from public.watch_history where user_id = u;
  insert into public.watch_history(user_id, drama_id, episode_number, position_seconds, updated_at)
  values (u, d_norm, 1, 20, now() - interval '4 days');
  perform public.enqueue_mobile_push_reminders();
  perform pg_temp.assert_true(
    exists(select 1 from public.mobile_push_jobs where kind = 'continue'
              and context->>'title' = 'Секрет миллиардера' and (context->>'stage')::int = 3),
    '16+ continue reminder carries title and 3-day stage'
  );

  -- Platform-filtered claim only returns matching platform (even on non-empty DBs).
  jobs := public.claim_mobile_push_jobs(50, array['ios'])::jsonb;
  perform pg_temp.assert_true(
    jsonb_array_length(jobs) >= 1
    and not exists (select 1 from jsonb_array_elements(jobs) e where e->>'platform' <> 'ios')
    and exists (select 1 from jsonb_array_elements(jobs) e where e->>'user_id' = u::text and e->>'platform' = 'ios'),
    'platform claim filter works'
  );

  -- Admin RPC requires aal2 MFA.
  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'aal', 'aal1')::text, true);
  begin
    perform public.admin_push_stats();
    raise exception 'allowed aal1 admin';
  exception when insufficient_privilege then null; end;

  perform set_config('request.jwt.claims', json_build_object('sub', admin_id, 'aal', 'aal2')::text, true);
  -- Adult campaign refused for iOS-only audience, masked for all-audience and skips iOS.
  begin
    perform public.admin_create_push_campaign('Премьера', 'Смотрите', d_adult, 'ios');
    raise exception 'allowed adult campaign on ios';
  exception when invalid_parameter_value then null; end;

  camp := public.admin_create_push_campaign('Взрослая тайна', 'Текст 18+', d_adult, 'all')::jsonb;
  perform pg_temp.assert_true((camp->>'mobile_targets')::int = 1 and (camp->>'web_targets')::int = 0, 'adult campaign targets only opted-in Android');
  perform pg_temp.assert_true(
    exists(select 1 from public.mobile_push_jobs where campaign_id = (camp->>'id')::uuid
              and (context->>'title') is null and (context->>'body') is null and (context->>'is_adult') = 'true'),
    'adult campaign strips title/body in queue'
  );
  perform public.admin_cancel_push_campaign((camp->>'id')::uuid);
  perform pg_temp.assert_true((select status = 'canceled' from public.push_campaigns where id = (camp->>'id')::uuid), 'campaign canceled');

  -- 4-slot prime-time helper & same-day 4h continue stage + lunch recommendation slot.
  perform pg_temp.assert_true(public._push_daily_slot(time '10:15') = 'morning', 'morning slot');
  perform pg_temp.assert_true(public._push_daily_slot(time '13:00') = 'lunch', 'lunch slot');
  perform pg_temp.assert_true(public._push_daily_slot(time '19:00') = 'dinner', 'dinner slot');
  perform pg_temp.assert_true(public._push_daily_slot(time '21:30') = 'bedtime', 'bedtime slot');
  perform pg_temp.assert_true(public._push_daily_slot(time '03:00') is null, 'night quiet hours');

  delete from public.mobile_push_jobs where token_id in (select id from public.mobile_push_tokens where user_id = u);
  delete from public.watch_history where user_id = u;
  select name into day_zone from pg_timezone_names
   where (now() at time zone name)::time between time '12:15' and time '15:00' limit 1;
  update public.mobile_push_tokens
     set timezone = day_zone, created_at = now() - interval '2 hours'
   where user_id = u and platform = 'ios';
  perform public.enqueue_mobile_push_reminders();
  perform pg_temp.assert_true(
    exists(select 1 from public.mobile_push_jobs j join public.mobile_push_tokens t on t.id = j.token_id
            where t.user_id = u and t.platform = 'ios' and j.kind = 'recommendation'
              and j.context->>'slot' = 'lunch'),
    'lunch prime-time slot enqueues recommendation with slot=lunch'
  );

  raise notice 'PASS: mobile push tokens, 18+ masking, 4-slot daily schedule, admin MFA campaigns';
end $$;
