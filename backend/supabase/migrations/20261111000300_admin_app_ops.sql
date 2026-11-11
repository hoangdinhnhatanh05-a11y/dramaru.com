-- Admin panel (/admin/) tools for running the apps without SQL:
--   «Приложение»: offered / required update per platform and maintenance
--     (the app_settings keys of migration 20261111000200_app_config.sql);
--   «Удаление аккаунтов»: the deletion requests filed from the apps and the
--     website (migration 20261111000100), carried out or canceled from the panel.
-- Every function checks is_admin() on the server, like the other admin_* RPCs.

-- who carried out or canceled a request from the panel (null: the account
-- itself, or SQL); plain uuid like user_id, so the row outlives the admin too
alter table public.account_deletion_requests
  add column if not exists processed_by uuid,
  add column if not exists canceled_by uuid;

-- ---------------------------------------------------------------- app config

create or replace function public._admin_app_builds(p_key text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'ios', coalesce((s.value->>'ios')::integer, 0),
    'android', coalesce((s.value->>'android')::integer, 0))
  from (select (select value from public.app_settings where key = p_key) as value) s
$$;
revoke all on function public._admin_app_builds(text) from public, anon, authenticated;

create or replace function public.admin_get_app_config() returns json
language plpgsql stable security definer set search_path = '' as $$
declare
  maint jsonb := (select value from public.app_settings where key = 'maintenance');
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  return json_build_object(
    'min_build', public._admin_app_builds('app_min_build'),
    'latest_build', public._admin_app_builds('app_latest_build'),
    'store_urls', coalesce((select value from public.app_settings where key = 'app_store_urls'),
      '{}'::jsonb),
    'maintenance', json_build_object(
      'enabled', coalesce((maint->>'enabled')::boolean, false),
      'message', coalesce(maint->>'message', '')));
end $$;

-- Builds of one platform. A required build above the latest one would block
-- every viewer with nothing to update to, so min <= latest is enforced.
create or replace function public.admin_set_app_builds(p_platform text,
  p_latest_build integer, p_min_build integer) returns json
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_platform is null or p_platform not in ('ios', 'android') then
    raise exception 'BAD_PLATFORM' using errcode = '22023';
  end if;
  if p_latest_build is null or p_min_build is null
     or p_latest_build not between 0 and 1000000
     or p_min_build not between 0 and 1000000 then
    raise exception 'BAD_BUILD' using errcode = '22023';
  end if;
  if p_min_build > p_latest_build then
    raise exception 'MIN_ABOVE_LATEST' using errcode = '22023';
  end if;
  insert into public.app_settings(key, value) values
    ('app_latest_build', jsonb_build_object(p_platform, p_latest_build)),
    ('app_min_build', jsonb_build_object(p_platform, p_min_build))
  on conflict (key) do update
    set value = coalesce(public.app_settings.value, '{}'::jsonb) || excluded.value;
  return public.admin_get_app_config();
end $$;

create or replace function public.admin_set_maintenance(p_enabled boolean,
  p_message text default '') returns json
language plpgsql security definer set search_path = '' as $$
declare
  message text := btrim(coalesce(p_message, ''));
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_enabled is null then raise exception 'BAD_MAINTENANCE' using errcode = '22023'; end if;
  if char_length(message) > 500 then raise exception 'MESSAGE_TOO_LONG' using errcode = '22023'; end if;
  insert into public.app_settings(key, value)
    values ('maintenance', jsonb_build_object('enabled', p_enabled, 'message', message))
  on conflict (key) do update set value = excluded.value;
  return public.admin_get_app_config();
end $$;

-- ---------------------------------------------------------------- deletion requests

-- p_status: pending (deadline first), done, canceled or all (newest first).
create or replace function public.admin_list_account_deletions(
  p_status text default 'pending', p_offset integer default 0, p_limit integer default 20)
returns json language plpgsql stable security definer set search_path = '' as $$
declare
  status_filter text := coalesce(p_status, 'pending');
  page_offset integer := greatest(coalesce(p_offset, 0), 0);
  page_limit integer := least(greatest(coalesce(p_limit, 20), 1), 100);
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if status_filter not in ('pending', 'done', 'canceled', 'all') then
    raise exception 'BAD_STATUS' using errcode = '22023';
  end if;
  return json_build_object(
    'total', (select count(*) from public.account_deletion_requests r
              where status_filter = 'all' or r.status = status_filter),
    'items', coalesce((select json_agg(t) from (
      select r.id, r.email, r.source, r.status, r.requested_at, r.due_at,
             r.canceled_at, r.processed_at, r.snapshot,
             u.id is not null as account_exists,
             coalesce(u.raw_app_meta_data->>'demo_account', '') = 'true' as demo_account,
             exists(select 1 from public.admin_users a where a.user_id = r.user_id) as admin_account,
             r.processed_by is not null as by_admin_processed,
             r.canceled_by is not null as by_admin_canceled
      from public.account_deletion_requests r
      left join auth.users u on u.id = r.user_id
      where status_filter = 'all' or r.status = status_filter
      order by case when r.status = 'pending' then r.due_at end asc nulls last,
               r.requested_at desc, r.id
      offset page_offset limit page_limit) t), '[]'::json));
end $$;

-- Carries out a pending request. The admin types the account email again:
-- a deletion cannot be undone, so a wrong row or a stray click must not run it.
create or replace function public.admin_process_account_deletion(p_request uuid,
  p_confirm_email text) returns json
language plpgsql security definer set search_path = '' as $$
declare
  r public.account_deletion_requests;
  result json;
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  select * into r from public.account_deletion_requests where id = p_request for update;
  if not found then raise exception 'REQUEST_NOT_FOUND'; end if;
  if r.status <> 'pending' then raise exception 'REQUEST_NOT_PENDING'; end if;
  if r.email is null
     or lower(btrim(coalesce(p_confirm_email, ''))) <> lower(btrim(r.email)) then
    raise exception 'CONFIRM_EMAIL_MISMATCH';
  end if;
  -- refuses demo and admin accounts; keeps payment records (see that migration)
  result := public.admin_execute_account_deletion(r.id);
  update public.account_deletion_requests set processed_by = auth.uid() where id = r.id;
  return result;
end $$;

-- For a request that must not be carried out (App Review demo account, a
-- request the owner withdrew by email). The account stays as it is.
create or replace function public.admin_cancel_account_deletion(p_request uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  update public.account_deletion_requests
    set status = 'canceled', canceled_at = now(), canceled_by = auth.uid()
    where id = p_request and status = 'pending';
  if not found then
    if exists(select 1 from public.account_deletion_requests where id = p_request) then
      raise exception 'REQUEST_NOT_PENDING';
    end if;
    raise exception 'REQUEST_NOT_FOUND';
  end if;
end $$;

do $$
declare fn text;
begin
  foreach fn in array array[
    'public.admin_get_app_config()',
    'public.admin_set_app_builds(text, integer, integer)',
    'public.admin_set_maintenance(boolean, text)',
    'public.admin_list_account_deletions(text, integer, integer)',
    'public.admin_process_account_deletion(uuid, text)',
    'public.admin_cancel_account_deletion(uuid)'] loop
    execute format('revoke all on function %s from public, anon', fn);
    execute format('grant execute on function %s to authenticated', fn);
  end loop;
end $$;
