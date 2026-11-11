-- Admin panel RPCs for app config and account deletion requests
-- (migration 20261111000300). Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/admin-app-ops.sql
create or replace function pg_temp.assert_true(ok boolean,label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %',label; end if;
end $$;
create or replace function pg_temp.expect_error(statement text,code text) returns void
language plpgsql as $$ begin
  begin
    execute statement;
    raise exception 'Statement unexpectedly succeeded: %',statement;
  exception when raise_exception or invalid_parameter_value or insufficient_privilege then
    if sqlerrm<>code then raise; end if;
  end;
end $$;
-- aal2: a session that passed the authenticator-app code (migration 20261112000100)
create or replace function pg_temp.as_user(id uuid, aal text default 'aal2') returns void
language plpgsql as $$ begin
  perform set_config('request.jwt.claim.sub',coalesce(id::text,''),true);
  perform set_config('request.jwt.claims',json_build_object('sub',id,'aal',aal)::text,true);
end $$;
do $$
declare admin uuid:=gen_random_uuid(); member uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid(); demo uuid:=gen_random_uuid();
  fn text; cfg json; page json; req uuid; other_req uuid; demo_req uuid; done json;
begin
  insert into auth.users(id,email,is_anonymous,email_confirmed_at) values
    (admin,'admin-'||admin||'@example.invalid',false,now()),
    (member,'Member-'||member||'@Example.invalid',false,now()),
    (other,other||'@example.invalid',false,now());
  insert into auth.users(id,email,is_anonymous,email_confirmed_at,raw_app_meta_data)
    values(demo,demo||'@example.invalid',false,now(),'{"demo_account":true}');
  insert into public.admin_users(user_id) values(admin);

  -- privileges: no anon access; every function refuses accounts that are not admins
  foreach fn in array array['public.admin_get_app_config()',
    'public.admin_set_app_builds(text,integer,integer)','public.admin_set_maintenance(boolean,text)',
    'public.admin_list_account_deletions(text,integer,integer)',
    'public.admin_process_account_deletion(uuid,text)','public.admin_cancel_account_deletion(uuid)'] loop
    perform pg_temp.assert_true(not has_function_privilege('anon',fn,'EXECUTE'),'anon cannot call '||fn);
  end loop;
  perform pg_temp.assert_true(not has_function_privilege('authenticated','public._admin_app_builds(text)','EXECUTE'),'helper is private');
  perform pg_temp.as_user(member);
  perform pg_temp.expect_error('select public.admin_get_app_config()','FORBIDDEN');
  perform pg_temp.expect_error('select public.admin_set_app_builds(''ios'',10,10)','FORBIDDEN');
  perform pg_temp.expect_error('select public.admin_set_maintenance(true,''x'')','FORBIDDEN');
  perform pg_temp.expect_error('select public.admin_list_account_deletions()','FORBIDDEN');
  perform pg_temp.expect_error(format('select public.admin_cancel_account_deletion(%L)',gen_random_uuid()),'FORBIDDEN');
  perform pg_temp.expect_error(format('select public.admin_process_account_deletion(%L,%L)',gen_random_uuid(),'x'),'FORBIDDEN');

  -- an admin whose session has not passed the second step is refused too
  perform pg_temp.as_user(admin,'aal1');
  perform pg_temp.expect_error('select public.admin_get_app_config()','FORBIDDEN');
  perform pg_temp.expect_error(format('select public.admin_process_account_deletion(%L,%L)',gen_random_uuid(),'x'),'FORBIDDEN');

  -- app config: builds per platform, the other platform untouched
  perform pg_temp.as_user(admin);
  update public.app_settings set value='{"ios":8,"android":8}' where key in ('app_min_build','app_latest_build');
  cfg:=public.admin_set_app_builds('android',10,9);
  perform pg_temp.assert_true((cfg->'latest_build'->>'android')::int=10 and (cfg->'min_build'->>'android')::int=9,'android builds saved');
  perform pg_temp.assert_true((cfg->'latest_build'->>'ios')::int=8 and (cfg->'min_build'->>'ios')::int=8,'ios builds untouched');
  perform pg_temp.assert_true((public.get_app_config('android',8)->>'update')='required','the app sees the required update');
  perform pg_temp.assert_true((public.get_app_config('android',9)->>'update')='recommended','the app sees the offered update');
  perform pg_temp.assert_true((public.get_app_config('ios',8)->>'update')='none','ios unchanged for the app');
  perform pg_temp.expect_error('select public.admin_set_app_builds(''ios'',10,11)','MIN_ABOVE_LATEST');
  perform pg_temp.expect_error('select public.admin_set_app_builds(''web'',10,10)','BAD_PLATFORM');
  perform pg_temp.expect_error('select public.admin_set_app_builds(''ios'',-1,0)','BAD_BUILD');
  perform pg_temp.expect_error('select public.admin_set_app_builds(''ios'',null,0)','BAD_BUILD');
  perform pg_temp.assert_true((public.admin_get_app_config()->'store_urls'->>'ios') like 'https://%','store links shown');

  -- maintenance: trimmed message, length limit, off again
  cfg:=public.admin_set_maintenance(true,'  Вернёмся к 03:00 МСК  ');
  perform pg_temp.assert_true((cfg->'maintenance'->>'enabled')::boolean and cfg->'maintenance'->>'message'='Вернёмся к 03:00 МСК','maintenance on');
  perform pg_temp.assert_true((public.get_app_config('ios',10)->>'maintenance')::boolean,'the app sees maintenance');
  perform pg_temp.expect_error(format('select public.admin_set_maintenance(true,%L)',repeat('я',501)),'MESSAGE_TOO_LONG');
  perform pg_temp.expect_error('select public.admin_set_maintenance(null,'''')','BAD_MAINTENANCE');
  cfg:=public.admin_set_maintenance(false,null);
  perform pg_temp.assert_true(not (cfg->'maintenance'->>'enabled')::boolean and cfg->'maintenance'->>'message'='','maintenance off');
  perform pg_temp.assert_true(not (public.get_app_config('ios',10)->>'maintenance')::boolean,'the app sees no maintenance');

  -- deletion requests filed by the accounts themselves
  perform pg_temp.as_user(member); perform public.request_account_deletion('ios');
  perform pg_temp.as_user(other); perform public.request_account_deletion('android');
  perform pg_temp.as_user(demo); perform public.request_account_deletion('ios');
  select id into req from public.account_deletion_requests where user_id=member and status='pending';
  select id into other_req from public.account_deletion_requests where user_id=other and status='pending';
  select id into demo_req from public.account_deletion_requests where user_id=demo and status='pending';
  update public.account_deletion_requests set due_at=now()+interval '2 days' where id=other_req;

  perform pg_temp.as_user(admin);
  page:=public.admin_list_account_deletions('pending',0,100);
  perform pg_temp.assert_true((page->>'total')::int>=3,'pending requests counted');
  perform pg_temp.assert_true((select (x->>'id')::uuid from json_array_elements(page->'items') x
    where (x->>'id')::uuid in (req,other_req,demo_req) limit 1)=other_req,'nearest deadline first');
  perform pg_temp.assert_true(exists(select 1 from json_array_elements(page->'items') x
    where (x->>'id')::uuid=demo_req and (x->>'demo_account')::boolean),'demo account flagged');
  perform pg_temp.assert_true((public.admin_list_account_deletions('all',0,1)->'items'->>0) is not null
    and json_array_length(public.admin_list_account_deletions('all',0,1)->'items')=1,'page limit');
  perform pg_temp.assert_true(json_array_length(public.admin_list_account_deletions('pending',0,1000)->'items')<=100,'page limit is capped');
  perform pg_temp.expect_error('select public.admin_list_account_deletions(''bogus'')','BAD_STATUS');

  -- carrying out needs the account email typed again (case and spaces ignored)
  perform pg_temp.expect_error(format('select public.admin_process_account_deletion(%L,%L)',req,other||'@example.invalid'),'CONFIRM_EMAIL_MISMATCH');
  perform pg_temp.expect_error(format('select public.admin_process_account_deletion(%L,null)',req),'CONFIRM_EMAIL_MISMATCH');
  perform pg_temp.assert_true(exists(select 1 from auth.users where id=member),'nothing deleted on a mismatch');
  done:=public.admin_process_account_deletion(req,'  member-'||member||'@example.INVALID ');
  perform pg_temp.assert_true(done->>'status'='done','request carried out');
  perform pg_temp.assert_true(not exists(select 1 from auth.users where id=member),'account deleted');
  perform pg_temp.assert_true((select processed_by=admin and email is null from public.account_deletion_requests where id=req),'admin recorded, email cleared');
  perform pg_temp.expect_error(format('select public.admin_process_account_deletion(%L,%L)',req,'x'),'REQUEST_NOT_PENDING');
  perform pg_temp.expect_error(format('select public.admin_process_account_deletion(%L,%L)',gen_random_uuid(),'x'),'REQUEST_NOT_FOUND');
  perform pg_temp.assert_true(exists(select 1 from json_array_elements(public.admin_list_account_deletions('done',0,100)->'items') x
    where (x->>'id')::uuid=req and (x->>'by_admin_processed')::boolean and x->>'email' is null
      and not (x->>'account_exists')::boolean),'done list shows the processed request');

  -- demo accounts are refused and can only be canceled; the account stays
  perform pg_temp.expect_error(format('select public.admin_process_account_deletion(%L,%L)',demo_req,demo||'@example.invalid'),'DEMO_ACCOUNT');
  perform pg_temp.assert_true((select status='pending' and processed_by is null from public.account_deletion_requests where id=demo_req),'refused deletion leaves the request untouched');
  perform public.admin_cancel_account_deletion(demo_req);
  perform pg_temp.assert_true((select status='canceled' and canceled_by=admin and canceled_at is not null from public.account_deletion_requests where id=demo_req),'admin cancel recorded');
  perform pg_temp.assert_true(exists(select 1 from auth.users where id=demo),'canceled request keeps the account');
  perform pg_temp.expect_error(format('select public.admin_cancel_account_deletion(%L)',demo_req),'REQUEST_NOT_PENDING');
  perform pg_temp.expect_error(format('select public.admin_cancel_account_deletion(%L)',gen_random_uuid()),'REQUEST_NOT_FOUND');
  -- the account can file a new request after an admin cancel
  perform pg_temp.as_user(demo);
  perform pg_temp.assert_true((public.request_account_deletion('ios')->>'status')='pending','new request after cancel');
end $$;
\echo 'PASS: admin app config (per-platform builds, min <= latest, maintenance) and account deletion requests (list, confirm-email deletion, demo refusal, cancel, admin-only); all fixtures rolled back.'
