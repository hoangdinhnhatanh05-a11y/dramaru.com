-- Run after all migrations inside a transaction; the runner must ROLLBACK.
-- No provider calls or messages: reserved fixture addresses and fake push endpoints only.
create function pg_temp.assert_true(ok boolean, label text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'FAIL: %',label; end if; end $$;

do $$
declare
  u uuid:=gen_random_uuid(); other_user uuid:=gen_random_uuid(); drama uuid:=gen_random_uuid();
  ep text:='https://fcm.googleapis.com/wp/fixture-'||gen_random_uuid();
  k text:=repeat('A',87); a text:=repeat('B',22); sid uuid; j uuid; token uuid; jobs jsonb; prefs jsonb; zone text; n integer;
begin
  perform pg_temp.assert_true(not has_table_privilege('authenticated','public.web_push_subscriptions','SELECT'),'subscription credentials private');
  perform pg_temp.assert_true(not has_table_privilege('anon','public.web_push_jobs','SELECT'),'queue private');
  perform pg_temp.assert_true(not has_function_privilege('authenticated','public.claim_web_push_jobs(integer)','EXECUTE'),'clients cannot claim delivery jobs');
  perform pg_temp.assert_true(not has_function_privilege('anon','public.save_web_push_subscription(text,text,text,boolean,boolean,text,text,boolean)','EXECUTE'),'anonymous API cannot subscribe');
  perform pg_temp.assert_true(has_function_privilege('service_role','public.claim_web_push_jobs(integer)','EXECUTE'),'worker can claim');
  insert into auth.users(id,email,email_confirmed_at,is_anonymous) values(u,u||'@example.invalid',now(),false),(other_user,other_user||'@example.invalid',now(),false);
  perform set_config('request.jwt.claim.sub',u::text,true);
  begin
    perform public.save_web_push_subscription('https://127.0.0.1/private',k,a);
    raise exception 'accepted private endpoint';
  exception when raise_exception then if sqlerrm<>'BAD_PUSH_ENDPOINT' then raise; end if; end;
  begin
    perform public.save_web_push_subscription(ep,k,a,false,false,'25:00','UTC');
    raise exception 'accepted invalid time';
  exception when raise_exception then if sqlerrm<>'BAD_REMINDER_TIME' then raise; end if; end;
  prefs:=public.save_web_push_subscription(ep,k,a,true,true,'20:00','UTC',false)::jsonb;
  sid:=(prefs->>'id')::uuid;
  perform pg_temp.assert_true(prefs->>'rewards_enabled'='true' and not (prefs ? 'p256dh'),'only preferences returned');
  perform pg_temp.assert_true((prefs->>'next_reward_at')::timestamptz>now(),'next reminder in future');
  perform set_config('request.jwt.claim.sub',other_user::text,true);
  perform pg_temp.assert_true(public.get_web_push_preferences(ep) is null,'other account cannot read');
  perform public.remove_web_push_subscription(ep);
  perform pg_temp.assert_true(exists(select 1 from public.web_push_subscriptions where id=sid),'other account cannot delete');
  begin
    perform public.save_web_push_subscription(ep,repeat('C',87),a);
    raise exception 'accepted stolen endpoint';
  exception when raise_exception then if sqlerrm<>'SUBSCRIPTION_CONFLICT' then raise; end if; end;
  perform set_config('request.jwt.claim.sub',u::text,true);
  j:=public.request_web_push_test(ep);
  begin
    perform public.request_web_push_test(ep);
    raise exception 'accepted repeated test';
  exception when raise_exception then if sqlerrm<>'TOO_MANY_REQUESTS' then raise; end if; end;
  jobs:=public.claim_web_push_jobs(1)::jsonb;
  perform pg_temp.assert_true(jsonb_array_length(jobs)=1 and jobs->0->>'id'=j::text,'claim one test job');
  token:=(jobs->0->>'claim_token')::uuid;
  perform pg_temp.assert_true(public.claim_web_push_jobs(1)::jsonb='[]'::jsonb,'active lease not claimed twice');
  perform public.finish_web_push_job(j,gen_random_uuid(),true,201);
  perform pg_temp.assert_true((select status='sending' from public.web_push_jobs where id=j),'stale lease cannot acknowledge');
  perform public.finish_web_push_job(j,token,false,429);
  perform pg_temp.assert_true((select status='pending' and available_at>now() from public.web_push_jobs where id=j),'rate limit retries with backoff');
  update public.web_push_jobs set available_at=now()-interval '1 second' where id=j;
  jobs:=public.claim_web_push_jobs(1)::jsonb; token:=(jobs->0->>'claim_token')::uuid;
  perform public.finish_web_push_job(j,token,true,201);
  perform pg_temp.assert_true((select status='sent' and attempts=2 from public.web_push_jobs where id=j),'success after retry');

  update public.web_push_subscriptions set next_reward_at=now()-interval '1 minute' where id=sid;
  perform public.enqueue_web_push_reminders();
  update public.web_push_subscriptions set next_reward_at=now()-interval '1 minute' where id=sid;
  perform public.enqueue_web_push_reminders();
  perform pg_temp.assert_true((select count(*)=1 from public.web_push_jobs where subscription_id=sid and kind='reward'),'daily reminders deduplicated');
  perform public.claim_daily_checkin();
  begin perform public.claim_daily_checkin(); raise exception 'duplicate reward';
  exception when raise_exception then if sqlerrm<>'ALREADY_CLAIMED' then raise; end if; end;
  jobs:=public.claim_web_push_jobs(10)::jsonb;
  perform pg_temp.assert_true(jobs='[]'::jsonb,'already-claimed bonus not sent');
  perform pg_temp.assert_true((select status='canceled' from public.web_push_jobs where subscription_id=sid and kind='reward'),'reward canceled after claim');
  perform pg_temp.assert_true((select count(*)=1 from public.daily_checkins where user_id=u),'one daily reward record');

  insert into public.dramas(id,title,is_published) values(drama,'Notification test fixture',true);
  insert into public.episodes(drama_id,episode_number,video_url,duration_seconds) values(drama,1,'https://example.invalid/1.mp4',60),(drama,2,'https://example.invalid/2.mp4',60);
  insert into public.watch_history(user_id,drama_id,episode_number,position_seconds,updated_at) values(u,drama,1,20,now()-interval '25 hours');
  select name into zone from pg_timezone_names where (now() at time zone name)::time between time '11:00' and time '19:00' limit 1;
  update public.web_push_subscriptions set timezone=zone where id=sid;
  perform public.enqueue_web_push_reminders(); perform public.enqueue_web_push_reminders();
  perform pg_temp.assert_true((select count(*)=1 from public.web_push_jobs where subscription_id=sid and kind='continue'),'continue reminder deduplicated');
  select name into zone from pg_timezone_names where (now() at time zone name)::time between time '00:00' and time '09:00' limit 1;
  update public.web_push_subscriptions set timezone=zone where id=sid;
  perform pg_temp.assert_true(public.claim_web_push_jobs(10)::jsonb='[]'::jsonb,'quiet hours apply at delivery');
  update public.watch_history set updated_at=now() where user_id=u;
  perform public.claim_web_push_jobs(10);
  perform pg_temp.assert_true((select status='canceled' from public.web_push_jobs where subscription_id=sid and kind='continue'),'resumed viewing cancels reminder');
  update public.watch_history set episode_number=2,position_seconds=60,updated_at=now()-interval '26 hours' where user_id=u;
  select name into zone from pg_timezone_names where (now() at time zone name)::time between time '11:00' and time '19:00' limit 1;
  update public.web_push_subscriptions set timezone=zone where id=sid;
  perform public.enqueue_web_push_reminders();
  perform pg_temp.assert_true((select count(*)=1 from public.web_push_jobs where subscription_id=sid and kind='continue'),'finished series not reminded');

  -- Switching accounts with possession of subscription keys discards old pending jobs.
  perform set_config('request.jwt.claim.sub',other_user::text,true);
  prefs:=public.save_web_push_subscription(ep,k,a)::jsonb;
  perform pg_temp.assert_true(not exists(select 1 from public.web_push_jobs where subscription_id=sid),'old account jobs removed');
  sid:=(prefs->>'id')::uuid;
  j:=public.request_web_push_test(ep); jobs:=public.claim_web_push_jobs(1)::jsonb;
  perform public.finish_web_push_job(j,(jobs->0->>'claim_token')::uuid,false,410);
  perform pg_temp.assert_true(not exists(select 1 from public.web_push_subscriptions where id=sid),'expired provider subscription removed');
  perform pg_temp.assert_true(not exists(select 1 from public.web_push_jobs where subscription_id=sid),'expired subscription jobs removed');
  prefs:=public.save_web_push_subscription(ep,k,a)::jsonb; sid:=(prefs->>'id')::uuid;
  perform public.request_web_push_test(ep);
  delete from auth.users where id=other_user;
  perform pg_temp.assert_true(not exists(select 1 from public.web_push_subscriptions where id=sid),'account deletion removes subscriptions');
  perform pg_temp.assert_true(not exists(select 1 from public.web_push_jobs where subscription_id=sid),'account deletion removes jobs');
  raise notice 'PASS: browser notifications permissions, ownership, scheduling, claims, retries, account lifecycle';
end $$;
