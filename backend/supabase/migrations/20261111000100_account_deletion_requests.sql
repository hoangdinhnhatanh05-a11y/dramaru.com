-- In-app account deletion (App Store 5.1.1(v), Google Play account deletion).
-- A verified account files a request from the app or website. An operator
-- carries it out within 30 days with admin_execute_account_deletion(), which
-- keeps payment records (user_id set to null) for tax and 54-FZ duties.
-- The old delete_my_account() stays disabled: it removed paid entitlements at
-- once, with no way to cancel a mistaken or hijacked request.

create table public.account_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  -- plain uuid, no foreign key: the row must survive the account so that a
  -- completed deletion can be applied again after a backup restore
  user_id uuid not null,
  -- contact address while pending; cleared once the deletion is carried out
  email text,
  source text not null default 'app' check (source in ('ios','android','web','app')),
  status text not null default 'pending' check (status in ('pending','canceled','done')),
  requested_at timestamptz not null default now(),
  due_at timestamptz not null default (now() + interval '30 days'),
  canceled_at timestamptz,
  processed_at timestamptz,
  -- balance and payment totals at deletion time (refund disputes, accounting)
  snapshot jsonb
);
create unique index account_deletion_one_pending
  on public.account_deletion_requests(user_id) where status = 'pending';
create index account_deletion_requests_status_due
  on public.account_deletion_requests(status, due_at);

-- Only the SECURITY DEFINER functions below touch this table.
alter table public.account_deletion_requests enable row level security;
revoke all on public.account_deletion_requests from public, anon, authenticated;

create or replace function public._account_deletion_json(r public.account_deletion_requests)
returns json language sql stable set search_path = '' as $$
  select case when r.id is null then null else json_build_object(
    'status', r.status, 'requested_at', r.requested_at, 'due_at', r.due_at) end
$$;
revoke all on function public._account_deletion_json(public.account_deletion_requests)
  from public, anon, authenticated;

-- Pending request of the signed-in account, or null.
create or replace function public.get_my_account_deletion() returns json
language sql stable security definer set search_path = '' as $$
  select public._account_deletion_json(r)
  from public.account_deletion_requests r
  where r.user_id = auth.uid() and r.status = 'pending'
$$;

-- Files (or returns the existing) deletion request of a verified account.
create or replace function public.request_account_deletion(p_source text default 'app')
returns json language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  r public.account_deletion_requests;
begin
  if uid is null then raise exception 'NOT_AUTHENTICATED'; end if;
  if not public._is_registered_user(uid) then raise exception 'ACCOUNT_REQUIRED'; end if;
  select * into r from public.account_deletion_requests
    where user_id = uid and status = 'pending';
  if found then return public._account_deletion_json(r); end if;
  insert into public.account_deletion_requests(user_id, email, source)
    values (uid, (select email from auth.users where id = uid),
            case when p_source in ('ios','android','web') then p_source else 'app' end)
    on conflict (user_id) where status = 'pending' do nothing
    returning * into r;
  if r.id is null then
    -- a parallel call won the race
    select * into r from public.account_deletion_requests
      where user_id = uid and status = 'pending';
  end if;
  return public._account_deletion_json(r);
end $$;

-- Withdraws the pending request; a no-op when there is none.
create or replace function public.cancel_account_deletion() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  update public.account_deletion_requests
    set status = 'canceled', canceled_at = now()
    where user_id = auth.uid() and status = 'pending';
end $$;

revoke all on function public.get_my_account_deletion() from public, anon;
revoke all on function public.request_account_deletion(text) from public, anon;
revoke all on function public.cancel_account_deletion() from public, anon;
grant execute on function public.get_my_account_deletion() to authenticated;
grant execute on function public.request_account_deletion(text) to authenticated;
grant execute on function public.cancel_account_deletion() to authenticated;

-- Operator only (SQL as postgres / service_role, never from the app):
--   select public.admin_execute_account_deletion('<request id>');
-- Deletes the auth user and everything that cascades from it (profile, coins,
-- VIP, unlocks, favorites, history, signals, push subscriptions, email queue).
-- payment_orders, purchases, consents and episode_reports keep their rows with
-- user_id = null. Demo (App Review) and admin accounts are refused.
create or replace function public.admin_execute_account_deletion(p_request uuid)
returns json language plpgsql security definer set search_path = '' as $$
declare
  r public.account_deletion_requests;
  u auth.users;
  snap jsonb;
begin
  select * into r from public.account_deletion_requests where id = p_request for update;
  if not found then raise exception 'REQUEST_NOT_FOUND'; end if;
  if r.status <> 'pending' then raise exception 'REQUEST_NOT_PENDING'; end if;

  select * into u from auth.users where id = r.user_id for update;
  if found then
    if coalesce(u.raw_app_meta_data->>'demo_account', '') = 'true' then
      raise exception 'DEMO_ACCOUNT';
    end if;
    if exists(select 1 from public.admin_users where user_id = u.id) then
      raise exception 'ADMIN_ACCOUNT';
    end if;
    snap := jsonb_build_object(
      'coins', (select p.coins from public.profiles p where p.id = u.id),
      'vip_until', (select p.vip_until from public.profiles p where p.id = u.id),
      'coins_by_reason', (select coalesce(jsonb_object_agg(reason, total), '{}'::jsonb)
        from (select reason, sum(amount) as total from public.coin_transactions
              where user_id = u.id group by reason) t),
      'paid_orders', (select count(*) from public.payment_orders
        where user_id = u.id and status = 'paid'),
      'paid_kopecks', (select coalesce(sum(amount_kopecks), 0) from public.payment_orders
        where user_id = u.id and status = 'paid'));
    -- GoTrue audit entries carry the email and IP (PRV-3)
    delete from auth.audit_log_entries where payload->>'actor_id' = u.id::text;
    delete from auth.users where id = u.id;
  end if;

  update public.account_deletion_requests
    set status = 'done', processed_at = now(), email = null,
        snapshot = coalesce(snap, '{"account":"already_absent"}'::jsonb)
    where id = r.id
    returning * into r;
  return json_build_object('id', r.id, 'status', r.status,
    'processed_at', r.processed_at, 'snapshot', r.snapshot);
end $$;
revoke all on function public.admin_execute_account_deletion(uuid)
  from public, anon, authenticated;
grant execute on function public.admin_execute_account_deletion(uuid) to service_role;
