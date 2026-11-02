-- Queue confirmation mail in the same transaction that settles a payment.
-- Both T-Kassa webhooks and GetState reconciliation use confirm_payment_order().
create table public.payment_email_outbox (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.payment_orders(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  recipient text not null check (recipient <> '' and recipient !~ E'[\r\n]'),
  payload jsonb not null,
  status text not null default 'pending'
    check (status in ('pending', 'sending', 'sent', 'failed', 'canceled')),
  attempts integer not null default 0 check (attempts >= 0),
  available_at timestamptz not null default now(),
  locked_at timestamptz,
  claim_token uuid,
  sent_at timestamptz,
  last_error_code text,
  created_at timestamptz not null default now()
);
create index payment_email_outbox_pending_idx on public.payment_email_outbox(available_at)
  where status = 'pending';
alter table public.payment_email_outbox enable row level security;
revoke all on public.payment_email_outbox from public, anon, authenticated;
grant select on public.payment_email_outbox to service_role;

create function public.enqueue_payment_confirmation_email() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.provider_status is distinct from 'CONFIRMED' or new.paid_at is null then
    return new;
  end if;
  insert into public.payment_email_outbox(order_id, user_id, recipient, payload)
  select new.id, u.id, u.email, jsonb_build_object(
    'order_id', new.id, 'title', new.product_snapshot->>'title',
    'amount_kopecks', new.amount_kopecks, 'paid_at', new.paid_at,
    'kind', new.product_snapshot->>'kind',
    'vip_days', new.product_snapshot->'vip_days',
    'coins', new.product_snapshot->'coins',
    'bonus_coins', new.product_snapshot->'bonus_coins')
  from auth.users u
  where u.id = new.user_id and not u.is_anonymous
    and u.email_confirmed_at is not null and coalesce(u.email, '') <> ''
  on conflict (order_id) do nothing;
  return new;
end;
$$;
revoke all on function public.enqueue_payment_confirmation_email() from public, anon, authenticated;
create trigger queue_payment_confirmation_email
after update of status on public.payment_orders
for each row when (new.status = 'paid' and old.status is distinct from 'paid')
execute function public.enqueue_payment_confirmation_email();

create function public.claim_payment_emails(p_limit integer default 1, p_hourly_limit integer default 20)
returns setof public.payment_email_outbox
language plpgsql security definer set search_path = '' as $$
declare
  remaining integer;
begin
  -- Serialize quota reservation, while row locks also protect individual claims.
  if not pg_try_advisory_xact_lock(hashtextextended('dramaru:payment-email-claim', 0)) then
    return;
  end if;

  delete from public.payment_email_outbox
  where status in ('sent', 'failed', 'canceled') and created_at < now() - interval '30 days';

  -- Do not send stale confirmations after a refund, account removal or email change.
  update public.payment_email_outbox e set status = 'canceled', claim_token = null, locked_at = null
  where e.status in ('pending', 'sending') and not exists (
    select 1 from public.payment_orders o join auth.users u on u.id = o.user_id
    where o.id = e.order_id and o.status = 'paid' and u.email = e.recipient
      and u.email_confirmed_at is not null and not u.is_anonymous
  );
  update public.payment_email_outbox
  set status = case when attempts >= 8 then 'failed' else 'pending' end,
      claim_token = null, locked_at = null, last_error_code = 'LEASE_EXPIRED'
  where status = 'sending' and locked_at < now() - interval '10 minutes';

  select least(greatest(p_hourly_limit, 1), 100) - count(*)::integer into remaining
  from public.payment_email_outbox
  where status = 'sending' or (status = 'sent' and sent_at > now() - interval '1 hour');
  if remaining <= 0 then return; end if;

  return query
  with candidates as (
    select id from public.payment_email_outbox
    where status = 'pending' and available_at <= now() and attempts < 8
    order by available_at, created_at
    limit least(greatest(p_limit, 1), 5, remaining)
    for update skip locked
  )
  update public.payment_email_outbox e
  set status = 'sending', attempts = attempts + 1, locked_at = now(), claim_token = gen_random_uuid()
  from candidates c where e.id = c.id returning e.*;
end;
$$;

create function public.finish_payment_email(
  p_id uuid, p_claim_token uuid, p_delivered boolean,
  p_error_code text default null, p_retryable boolean default true)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  updated integer;
begin
  update public.payment_email_outbox
  set status = case when p_delivered then 'sent'
                    when attempts >= 8 or not p_retryable then 'failed' else 'pending' end,
      sent_at = case when p_delivered then now() else sent_at end,
      available_at = case when p_delivered then available_at
        else now() + make_interval(secs => least(3600, 60 * power(2, least(attempts - 1, 6)))::integer) end,
      last_error_code = case when p_delivered then null
        else left(regexp_replace(coalesce(p_error_code, 'UNKNOWN'), '[^A-Za-z0-9_:-]', '', 'g'), 80) end,
      locked_at = null, claim_token = null
  where id = p_id and status = 'sending' and claim_token = p_claim_token;
  get diagnostics updated = row_count;
  return updated = 1;
end;
$$;
revoke all on function public.claim_payment_emails(integer, integer) from public, anon, authenticated;
revoke all on function public.finish_payment_email(uuid, uuid, boolean, text, boolean) from public, anon, authenticated;
grant execute on function public.claim_payment_emails(integer, integer) to service_role;
grant execute on function public.finish_payment_email(uuid, uuid, boolean, text, boolean) to service_role;
