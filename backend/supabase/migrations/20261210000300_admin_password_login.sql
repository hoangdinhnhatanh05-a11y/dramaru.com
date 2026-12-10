-- Admin panel sign-in by username + password, without the authenticator-app step.
-- The owner chose password-only admin sign-in (2026-12-10): /admin/ now signs in with
-- supabase.auth.signInWithPassword using an internal address <username>@admin.dramaru.com
-- (no mailbox needed), created by deploy/scripts/admin-user.sh. Such a session is aal1, so
-- is_admin() no longer asks for aal = 'aal2'; being in admin_users is enough again.
-- admin-upload and admin-health drop the same check. Undoing this means re-applying the
-- body of 20261112000100_admin_mfa.sql and the web/edge changes of the same commit.

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null
    and exists (select 1 from public.admin_users where user_id = auth.uid())
$$;
revoke execute on function public.is_admin() from public, anon, authenticated;

-- Passwords stay reserved (20261024001100_password_demo_only.sql) to accounts whose app_metadata
-- the server set: the App Store demo account and, now, admin accounts made by admin-user.sh
-- (app_metadata.admin_password = true). Users cannot write app_metadata, so a /signup with a
-- password on someone else's address is still stripped. Set app_metadata first and the password
-- in a separate update (Auth may write app_metadata after the password).
create or replace function public._only_demo_passwords() returns trigger
language plpgsql set search_path = '' as $$
begin
  if coalesce(new.encrypted_password, '') <> ''
     and coalesce(new.raw_app_meta_data ->> 'demo_account', '') <> 'true'
     and coalesce(new.raw_app_meta_data ->> 'admin_password', '') <> 'true' then
    new.encrypted_password := '';
  end if;
  return new;
end;
$$;
revoke execute on function public._only_demo_passwords() from public, anon, authenticated;
