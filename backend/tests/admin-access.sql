-- Admin functions need an account in admin_users; since migration 20261210000300
-- (username + password sign-in) the session's aal no longer matters.
-- Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/admin-access.sql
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

  -- password sign-in (aal1): full admin rights
  perform pg_temp.as_user(admin,'aal1');
  s:=public.admin_session();
  assert (s->>'admin')::boolean and s->>'aal'='aal1', 'admin session at aal1';
  assert public.is_admin(), 'aal1 admin is an admin';
  perform public.admin_list_dramas();
  perform public.admin_get_cdn_settings();
  perform public.admin_list_account_deletions();
  perform public.admin_list_episode_reports();

  -- a JWT without an aal claim is still the same account
  perform set_config('request.jwt.claims',json_build_object('sub',admin)::text,true);
  assert public.is_admin(), 'missing aal does not matter';

  -- ordinary accounts get nothing, at any aal
  perform pg_temp.as_user(member,'aal1');
  assert not public.is_admin(), 'member at aal1 is not an admin';
  assert pg_temp.forbidden('select public.admin_list_dramas()'), 'member refused at aal1';

  -- aal2 does not make an ordinary account an admin
  perform pg_temp.as_user(member,'aal2');
  s:=public.admin_session();
  assert not (s->>'admin')::boolean, 'member is not an admin';
  assert not public.is_admin(), 'aal2 alone grants nothing';
  assert pg_temp.forbidden('select public.admin_list_dramas()'), 'member refused at aal2';

  -- passwords: kept only when the server flagged the account (admin-user.sh / demo account)
  update auth.users set raw_app_meta_data = '{"admin_password":true}' where id = admin;
  update auth.users set encrypted_password = 'hash' where id in (admin, member);
  assert (select encrypted_password from auth.users where id = admin) = 'hash', 'admin password kept';
  assert (select encrypted_password from auth.users where id = member) = '', 'other passwords stripped';
  update auth.users set raw_app_meta_data = '{}' where id = admin;
  assert (select encrypted_password from auth.users where id = admin) = '', 'removing the flag strips it';

  -- signed out
  perform pg_temp.as_user(null,null);
  assert not (public.admin_session()->>'admin')::boolean, 'no session, no admin';
end $$;
\echo 'PASS: admin rights follow admin_users only (any aal); ordinary accounts get nothing.'
