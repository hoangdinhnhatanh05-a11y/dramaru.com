-- Two-factor sign-in for the admin panel (AUTH-1 / GAP2-3).
-- An admin signs in with the email code as before, then enters the 6-digit code
-- of an authenticator app (TOTP, Supabase Auth MFA). Only a session that passed
-- that second step carries aal = 'aal2' in its JWT, and every admin_* function
-- (through is_admin()) and the admin-upload function now require it. Someone who
-- only gets into the admin's mailbox can no longer delete accounts, turn on
-- maintenance or change the catalog.
--
-- Before applying this migration on a server, TOTP must be enabled in Auth
-- (GOTRUE_MFA_TOTP_ENROLL_ENABLED / _VERIFY_ENABLED, deploy/docker-compose.yml);
-- the admin then adds the authenticator on /admin/ at the next sign-in.
-- Lost phone: docs/admin-panel.md (remove the factor as postgres).

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
    and coalesce(auth.jwt()->>'aal', '') = 'aal2'
    and exists (select 1 from public.admin_users where user_id = auth.uid())
$$;
revoke execute on function public.is_admin() from public, anon, authenticated;

-- What the admin page needs before is_admin() can pass: whether the signed-in
-- account is an admin at all, and whether this session has passed the second
-- step. Says nothing about any other account.
create or replace function public.admin_session() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'admin', auth.uid() is not null
      and exists (select 1 from public.admin_users where user_id = auth.uid()),
    'aal', coalesce(auth.jwt()->>'aal', 'aal1'))
$$;
revoke all on function public.admin_session() from public, anon;
grant execute on function public.admin_session() to authenticated;
