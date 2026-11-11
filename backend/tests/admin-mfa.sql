-- Admin functions need a session that passed the authenticator-app code (aal2),
-- migration 20261112000100. Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/admin-mfa.sql
create or replace function pg_temp.as_user(id uuid, aal text) returns void
language plpgsql as $$ begin
  perform set_config('request.jwt.claim.sub',coalesce(id::text,''),true);
  perform set_config('request.jwt.claims',
    case when id is null then '' else json_build_object('sub',id,'aal',aal)::text end,true);
end $$;
create or replace function pg_temp.forbidden(statement text) returns boolean
language plpgsql as $$ begin
  execute statement;
  return false;
exception when insufficient_privilege then
  return sqlerrm = 'FORBIDDEN';
end $$;
do $$
declare admin uuid:=gen_random_uuid(); member uuid:=gen_random_uuid(); s json;
begin
  insert into auth.users(id,email,is_anonymous,email_confirmed_at) values
    (admin,admin||'@example.invalid',false,now()),(member,member||'@example.invalid',false,now());
  insert into public.admin_users(user_id) values(admin);

  assert not has_function_privilege('anon','public.admin_session()','EXECUTE'), 'anon cannot ask';
  assert has_function_privilege('authenticated','public.admin_session()','EXECUTE'), 'accounts can ask about themselves';
  assert not has_function_privilege('authenticated','public.is_admin()','EXECUTE'), 'is_admin stays internal';

  -- email code only (aal1): an admin account, but no admin rights yet
  perform pg_temp.as_user(admin,'aal1');
  s:=public.admin_session();
  assert (s->>'admin')::boolean and s->>'aal'='aal1', 'admin without the second step';
  assert not public.is_admin(), 'aal1 is not enough';
  assert pg_temp.forbidden('select public.admin_list_dramas()'), 'catalog closed at aal1';
  assert pg_temp.forbidden('select public.admin_get_cdn_settings()'), 'CDN settings closed at aal1';
  assert pg_temp.forbidden('select public.admin_list_account_deletions()'), 'deletions closed at aal1';
  assert pg_temp.forbidden('select public.admin_list_episode_reports()'), 'reports closed at aal1';

  -- a JWT without an aal claim counts as aal1
  perform set_config('request.jwt.claims',json_build_object('sub',admin)::text,true);
  assert not public.is_admin(), 'missing aal is not aal2';
  assert public.admin_session()->>'aal'='aal1', 'missing aal reported as aal1';

  -- after the authenticator code (aal2)
  perform pg_temp.as_user(admin,'aal2');
  assert public.is_admin(), 'admin at aal2';
  assert public.admin_session()->>'aal'='aal2', 'aal2 reported';
  perform public.admin_list_dramas();

  -- aal2 does not make an ordinary account an admin
  perform pg_temp.as_user(member,'aal2');
  s:=public.admin_session();
  assert not (s->>'admin')::boolean, 'member is not an admin';
  assert not public.is_admin(), 'aal2 alone grants nothing';
  assert pg_temp.forbidden('select public.admin_list_dramas()'), 'member refused at aal2';

  -- signed out
  perform pg_temp.as_user(null,null);
  assert not (public.admin_session()->>'admin')::boolean, 'no session, no admin';
end $$;
\echo 'PASS: admin rights need an admin account and an aal2 session; admin_session reports both; ordinary accounts get nothing at aal2.'
