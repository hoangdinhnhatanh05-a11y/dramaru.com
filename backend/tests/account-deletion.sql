-- Account deletion requests. Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/account-deletion.sql
create or replace function pg_temp.assert_true(ok boolean,label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %',label; end if;
end $$;
create or replace function pg_temp.expect_error(statement text,code text) returns void
language plpgsql as $$ begin
  begin
    execute statement;
    raise exception 'Statement unexpectedly succeeded: %',statement;
  exception when raise_exception then
    if sqlerrm<>code then raise; end if;
  end;
end $$;
do $$
declare guest uuid:=gen_random_uuid(); member uuid:=gen_random_uuid();
  other uuid:=gen_random_uuid(); demo uuid:=gen_random_uuid();
  first json; again json; req uuid; done json; ord uuid;
begin
  insert into auth.users(id,is_anonymous) values(guest,true);
  insert into auth.users(id,email,is_anonymous,email_confirmed_at) values
    (member,member||'@example.invalid',false,now()),
    (other,other||'@example.invalid',false,now());
  insert into auth.users(id,email,is_anonymous,email_confirmed_at,raw_app_meta_data)
    values(demo,demo||'@example.invalid',false,now(),'{"demo_account":true}');

  -- privileges: clients may only file, read and cancel their own request
  perform pg_temp.assert_true(not has_table_privilege('authenticated','public.account_deletion_requests','SELECT'),'clients cannot read the request table');
  perform pg_temp.assert_true(not has_table_privilege('anon','public.account_deletion_requests','SELECT'),'anon cannot read the request table');
  perform pg_temp.assert_true(not has_function_privilege('anon','public.request_account_deletion(text)','EXECUTE'),'anon cannot file a request');
  perform pg_temp.assert_true(has_function_privilege('authenticated','public.request_account_deletion(text)','EXECUTE'),'accounts can file a request');
  perform pg_temp.assert_true(not has_function_privilege('authenticated','public.admin_execute_account_deletion(uuid)','EXECUTE'),'accounts cannot execute deletions');
  perform pg_temp.assert_true(not has_function_privilege('anon','public.admin_execute_account_deletion(uuid)','EXECUTE'),'anon cannot execute deletions');
  perform pg_temp.assert_true(not has_function_privilege('authenticated','public.delete_my_account()','EXECUTE'),'old immediate deletion stays disabled');

  perform set_config('request.jwt.claim.sub','',true);
  perform pg_temp.expect_error('select public.request_account_deletion(''ios'')','NOT_AUTHENTICATED');

  perform set_config('request.jwt.claim.sub',guest::text,true);
  perform pg_temp.expect_error('select public.request_account_deletion(''ios'')','ACCOUNT_REQUIRED');
  perform pg_temp.assert_true(public.get_my_account_deletion() is null,'guest has no request');

  -- paid history that must survive the deletion
  perform set_config('request.jwt.claim.sub',member::text,true);
  perform public.claim_daily_checkin();
  insert into public.payment_orders(user_id,product_id,amount_kopecks,status,provider,paid_at,product_snapshot)
    values(member,'vip_month',29900,'paid','tkassa',now(),'{"kind":"vip","title":"fixture","coins":0,"bonus_coins":0,"vip_days":30}') returning id into ord;
  insert into public.consents(user_id,consent_type,document_version,granted,source)
    values(member,'pd_processing','fixture',true,'ios');
  insert into auth.audit_log_entries(id,payload,created_at)
    values(gen_random_uuid(),json_build_object('actor_id',member::text,'actor_username','x@example.invalid'),now());

  perform pg_temp.assert_true(public.get_my_account_deletion() is null,'no request before filing');
  first:=public.request_account_deletion('android');
  again:=public.request_account_deletion('ios');
  perform pg_temp.assert_true(first->>'status'='pending','request is pending');
  perform pg_temp.assert_true((first->>'due_at')::timestamptz between now()+interval '29 days' and now()+interval '31 days','due within 30 days');
  perform pg_temp.assert_true(first::text=again::text,'repeated request returns the same row');
  perform pg_temp.assert_true((select count(*)=1 from public.account_deletion_requests where user_id=member),'one row per pending request');
  perform pg_temp.assert_true((select source='android' and email=member||'@example.invalid' from public.account_deletion_requests where user_id=member),'source and contact email stored');
  perform pg_temp.assert_true(public.get_my_account_deletion()->>'status'='pending','member sees the pending request');

  -- another account neither sees nor cancels it
  perform set_config('request.jwt.claim.sub',other::text,true);
  perform pg_temp.assert_true(public.get_my_account_deletion() is null,'requests are private');
  perform public.cancel_account_deletion();
  perform pg_temp.assert_true((select status='pending' from public.account_deletion_requests where user_id=member),'other account cannot cancel');

  -- cancel, then file again
  perform set_config('request.jwt.claim.sub',member::text,true);
  perform public.cancel_account_deletion();
  perform pg_temp.assert_true(public.get_my_account_deletion() is null,'canceled request is gone for the member');
  perform pg_temp.assert_true((select status='canceled' and canceled_at is not null from public.account_deletion_requests where user_id=member),'cancel is recorded');
  perform public.request_account_deletion('ios');
  select id into req from public.account_deletion_requests where user_id=member and status='pending';

  -- operator executes it
  done:=public.admin_execute_account_deletion(req);
  perform pg_temp.assert_true(done->>'status'='done','request is done');
  perform pg_temp.assert_true(not exists(select 1 from auth.users where id=member),'auth user deleted');
  perform pg_temp.assert_true(not exists(select 1 from public.profiles where id=member),'profile deleted');
  perform pg_temp.assert_true(not exists(select 1 from public.coin_transactions where user_id=member),'coin ledger deleted');
  perform pg_temp.assert_true(not exists(select 1 from public.daily_checkins where user_id=member),'rewards deleted');
  perform pg_temp.assert_true(not exists(select 1 from auth.audit_log_entries where payload->>'actor_id'=member::text),'auth audit entries deleted');
  perform pg_temp.assert_true((select user_id is null and amount_kopecks=29900 and status='paid' from public.payment_orders where id=ord),'payment record kept without the account');
  perform pg_temp.assert_true(exists(select 1 from public.consents where user_id is null and document_version='fixture'),'consent log kept without the account');
  perform pg_temp.assert_true((select email is null and processed_at is not null from public.account_deletion_requests where id=req),'contact email cleared after deletion');
  perform pg_temp.assert_true((done->'snapshot'->>'paid_orders')::int=1 and (done->'snapshot'->>'paid_kopecks')::int=29900,'snapshot keeps payment totals');
  perform pg_temp.assert_true((done->'snapshot'->>'coins')::int>0,'snapshot keeps the coin balance');
  perform pg_temp.expect_error(format('select public.admin_execute_account_deletion(%L)',req),'REQUEST_NOT_PENDING');

  -- the App Review demo account is never deleted
  perform set_config('request.jwt.claim.sub',demo::text,true);
  perform public.request_account_deletion('ios');
  select id into req from public.account_deletion_requests where user_id=demo and status='pending';
  perform pg_temp.expect_error(format('select public.admin_execute_account_deletion(%L)',req),'DEMO_ACCOUNT');
  perform pg_temp.assert_true(exists(select 1 from auth.users where id=demo),'demo account kept');
  raise notice 'PASS: account deletion requests, privacy, cancel, operator deletion and retained payments';
end $$;
