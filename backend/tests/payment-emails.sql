-- Run with psql as supabase_admin after migrations. All fixtures roll back.
\set ON_ERROR_STOP on
begin;
do $$
declare
  buyer uuid := gen_random_uuid();
  unverified uuid := gen_random_uuid();
  order_a uuid := gen_random_uuid();
  order_b uuid := gen_random_uuid();
  order_c uuid := gen_random_uuid();
  order_d uuid := gen_random_uuid();
  product public.store_products;
  snapshot jsonb;
  item public.payment_email_outbox;
  old_token uuid;
  n integer;
begin
  if exists(select 1 from public.payment_email_outbox) then
    raise exception 'Run email integration checks only with an empty test queue';
  end if;
  if has_table_privilege('anon', 'public.payment_email_outbox', 'SELECT')
     or has_table_privilege('authenticated', 'public.payment_email_outbox', 'INSERT')
     or has_function_privilege('anon', 'public.claim_payment_emails(integer,integer)', 'EXECUTE')
     or has_function_privilege('authenticated', 'public.finish_payment_email(uuid,uuid,boolean,text,boolean)', 'EXECUTE') then
    raise exception 'Email queue is accessible to public API clients';
  end if;

  insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  values (buyer, 'payment-email-test@example.invalid', now(), false),
         (unverified, 'payment-email-unverified@example.invalid', null, false);
  select * into strict product from public.store_products where id = 'vip_week';
  snapshot := jsonb_build_object('kind', product.kind, 'title', 'Original purchased title',
    'coins', product.coins, 'bonus_coins', product.bonus_coins, 'vip_days', product.vip_days);
  insert into public.payment_orders(id, user_id, product_id, amount_kopecks, product_snapshot)
  values (order_a, buyer, product.id, 19900, snapshot),
         (order_b, buyer, product.id, 19900, snapshot),
         (order_c, buyer, product.id, 19900, snapshot);
  -- an unverified email cannot even hold an order (registered accounts only,
  -- migration 20261103000100), so no receipt can go to an unconfirmed address
  begin
    insert into public.payment_orders(id, user_id, product_id, amount_kopecks, product_snapshot)
    values (order_d, unverified, product.id, 19900, snapshot);
    raise exception 'Order created for an unverified email';
  exception when others then
    if sqlerrm <> 'ACCOUNT_REQUIRED' then raise; end if;
  end;

  if exists(select 1 from public.payment_email_outbox where user_id in (buyer, unverified)) then
    raise exception 'Unpaid order queued an email';
  end if;
  perform public.confirm_payment_order(order_b, order_b::text, 19901, 'Test');
  if exists(select 1 from public.payment_email_outbox where order_id = order_b) then
    raise exception 'Amount mismatch queued an email';
  end if;

  perform public.confirm_payment_order(order_a, order_a::text, 19900, 'Test');
  perform public.confirm_payment_order(order_a, order_a::text, 19900, 'Test');
  select count(*) into n from public.payment_email_outbox where order_id = order_a;
  if n <> 1 then raise exception 'Duplicate settlement must create one email, got %', n; end if;
  select * into strict item from public.payment_email_outbox where order_id = order_a;
  if item.payload->>'title' <> 'Original purchased title' then
    raise exception 'Email ignored purchased package snapshot';
  end if;

  select * into strict item from public.claim_payment_emails(1, 20);
  old_token := item.claim_token;
  if item.order_id <> order_a or item.attempts <> 1 then raise exception 'Bad first claim'; end if;
  if exists(select 1 from public.claim_payment_emails(1, 20)) then raise exception 'Live lease claimed twice'; end if;
  if public.finish_payment_email(item.id, gen_random_uuid(), true) then raise exception 'Wrong claim token accepted'; end if;
  perform public.finish_payment_email(item.id, item.claim_token, false, 'SMTP_451', true);
  if exists(select 1 from public.claim_payment_emails(1, 20)) then raise exception 'Backoff ignored'; end if;
  update public.payment_email_outbox set available_at = now() - interval '1 second' where id = item.id;
  select * into strict item from public.claim_payment_emails(1, 20);
  if item.claim_token = old_token or item.attempts <> 2 then raise exception 'Retry did not renew lease'; end if;
  if public.finish_payment_email(item.id, old_token, true) then raise exception 'Expired token accepted'; end if;
  perform public.finish_payment_email(item.id, item.claim_token, true);
  if exists(select 1 from public.claim_payment_emails(1, 20)) then raise exception 'Sent email was queued again'; end if;

  perform public.confirm_payment_order(order_c, order_c::text, 19900, 'Test');
  if exists(select 1 from public.claim_payment_emails(1, 1)) then raise exception 'Hourly sending limit ignored'; end if;
  perform public.record_payment_event(order_c, 'refunded', 'REFUNDED', order_c::text);
  perform public.claim_payment_emails(1, 20);
  if (select status from public.payment_email_outbox where order_id = order_c) <> 'canceled' then
    raise exception 'Refunded order retained a pending confirmation';
  end if;
  delete from auth.users where id in (buyer, unverified);
  if exists(select 1 from public.payment_email_outbox where user_id in (buyer, unverified)) then
    raise exception 'Account deletion retained recipient data';
  end if;
end;
$$;
rollback;
\echo 'Payment email SQL integration checks passed; all fixtures rolled back.'
