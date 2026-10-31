-- T-Kassa settlement invariants: bind every event to the bank PaymentId,
-- retain refund tombstones, and freeze package benefits when creating an order.
alter table public.payment_orders add column product_snapshot jsonb;
update public.payment_orders o set product_snapshot = jsonb_build_object(
  'kind', s.kind, 'title', s.title, 'coins', s.coins,
  'bonus_coins', s.bonus_coins, 'vip_days', s.vip_days)
from public.store_products s where s.id = o.product_id;
alter table public.payment_orders alter column product_snapshot set not null;
alter table public.payment_orders add constraint payment_product_snapshot_valid check (
  jsonb_typeof(product_snapshot) = 'object'
  and product_snapshot ?& array['kind','title','coins','bonus_coins','vip_days']
  and product_snapshot->>'kind' in ('coins', 'vip')
  and (product_snapshot->>'coins')::int >= 0
  and (product_snapshot->>'bonus_coins')::int >= 0
  and (product_snapshot->>'vip_days')::int >= 0
);

create or replace function public.create_payment_order(p_product_id text) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_user record;
  v_product public.store_products;
  v_email text;
  v_order public.payment_orders;
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;

  select u.is_anonymous, u.email, u.email_confirmed_at
    into v_user from auth.users u where u.id = v_uid;
  if not found or v_user.is_anonymous then raise exception 'ACCOUNT_REQUIRED'; end if;

  -- email chưa xác nhận (đang chờ mã) thì chưa dùng làm người nhận hóa đơn
  if v_user.email_confirmed_at is not null and coalesce(v_user.email, '') <> '' then
    v_email := v_user.email;
  end if;
  if v_email is null then raise exception 'CONTACT_REQUIRED'; end if;

  select * into v_product from public.store_products
   where id = p_product_id and is_active and price_rub_kopecks is not null;
  if not found then raise exception 'PRODUCT_NOT_FOUND'; end if;

  perform pg_advisory_xact_lock(hashtextextended(v_uid::text, 0));

  -- chặn bấm liên tục tạo hàng loạt đơn
  if (select count(*) from public.payment_orders
       where user_id = v_uid and created_at > now() - interval '10 minutes') >= 10 then
    raise exception 'TOO_MANY_ORDERS';
  end if;

  insert into public.payment_orders (user_id, product_id, amount_kopecks, product_snapshot)
  values (v_uid, v_product.id, v_product.price_rub_kopecks, jsonb_build_object(
    'kind', v_product.kind, 'title', v_product.title, 'coins', v_product.coins,
    'bonus_coins', v_product.bonus_coins, 'vip_days', v_product.vip_days))
  returning * into v_order;

  return json_build_object(
    'order_id', v_order.id,
    'status', v_order.status,
    'amount_kopecks', v_order.amount_kopecks,
    'product_id', v_product.id,
    'kind', v_product.kind,
    'title', v_product.title,
    'email', v_email);
end;
$$;

create or replace function public.record_payment_event(
  p_order_id uuid, p_status text, p_provider_status text default null,
  p_payment_id text default null, p_payment_url text default null, p_raw jsonb default null)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.payment_orders;
begin
  if p_status not in ('pending', 'failed', 'canceled', 'refunded') then
    raise exception 'BAD_STATUS';
  end if;

  select * into v_order from public.payment_orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;
  if v_order.provider_payment_id is not null and p_payment_id is not null
     and v_order.provider_payment_id <> p_payment_id then
    raise exception 'PAYMENT_MISMATCH';
  end if;

  update public.payment_orders o set
    status = case
      when o.status in ('paid', 'review') and p_status = 'refunded' then 'refunded'
      when o.status in ('paid', 'review', 'refunded') then o.status
      -- A refund can arrive before CONFIRMED: never grant a refunded order later.
      when p_status = 'refunded' then 'refunded'
      when o.status in ('failed', 'canceled') and p_status = 'pending' then o.status
      else p_status end,
    -- đơn đã trả tiền giữ trạng thái gốc CONFIRMED, trừ khi là hoàn tiền
    provider_status = case
      when o.status in ('paid', 'review', 'refunded') and p_status <> 'refunded' then o.provider_status
      else coalesce(p_provider_status, o.provider_status) end,
    provider_payment_id = coalesce(o.provider_payment_id, p_payment_id),
    payment_url = coalesce(p_payment_url, o.payment_url),
    raw = case when p_raw is null then o.raw
               else coalesce(o.raw, '{}'::jsonb)
                    || jsonb_build_object(lower(coalesce(p_provider_status, p_status)), p_raw) end,
    updated_at = now()
  where o.id = p_order_id
  returning * into v_order;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;

  return public._payment_order_json(v_order);
end;
$$;

create or replace function public.confirm_payment_order(
  p_order_id uuid, p_payment_id text, p_amount_kopecks bigint,
  p_environment text default null, p_raw jsonb default null)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.payment_orders;
  v_reason text;
  v_granted boolean := false;
  v_total int;
begin
  -- khóa dòng đơn: T-Bank gửi AUTHORIZED và CONFIRMED cùng lúc, và gửi lại nếu không nhận được OK
  select * into v_order from public.payment_orders where id = p_order_id for update;
  if not found then raise exception 'ORDER_NOT_FOUND'; end if;

  if v_order.status in ('paid', 'refunded') then
    return (public._payment_order_json(v_order)::jsonb || '{"granted": false}'::jsonb)::json;
  end if;

  if coalesce(p_payment_id, '') = '' then
    v_reason := 'PAYMENT_ID_MISSING';
  elsif p_amount_kopecks is distinct from v_order.amount_kopecks::bigint then
    v_reason := 'AMOUNT_MISMATCH';
  elsif v_order.provider_payment_id is not null and v_order.provider_payment_id <> p_payment_id then
    v_reason := 'PAYMENT_MISMATCH';
  end if;

  if v_reason is not null then
    -- tiền có thể đã bị trừ nhưng dữ liệu không khớp: không cộng gì, để chủ app kiểm tra tay
    update public.payment_orders o set
      status = 'review',
      provider_status = 'CONFIRMED',
      raw = coalesce(o.raw, '{}'::jsonb)
            || jsonb_build_object('review', jsonb_build_object(
                 'reason', v_reason, 'payment_id', p_payment_id,
                 'amount_kopecks', p_amount_kopecks, 'payload', p_raw)),
      updated_at = now()
    where o.id = p_order_id
    returning * into v_order;
    return (public._payment_order_json(v_order)::jsonb
            || jsonb_build_object('granted', false, 'reason', v_reason))::json;
  end if;

  update public.payment_orders o set
    status = 'paid',
    provider_status = 'CONFIRMED',
    provider_payment_id = p_payment_id,
    paid_at = now(),
    raw = coalesce(o.raw, '{}'::jsonb) || jsonb_build_object('confirmed', p_raw),
    updated_at = now()
  where o.id = p_order_id
  returning * into v_order;

  -- tài khoản đã bị xóa trước khi tiền về: giữ đơn để đối soát, không còn ai để cộng
  if v_order.user_id is null then
    return (public._payment_order_json(v_order)::jsonb
            || '{"granted": false, "reason": "USER_DELETED"}'::jsonb)::json;
  end if;

  -- Fulfil the exact package purchased, even if the catalog changes while
  -- payment is pending. The purchase key and order row lock prevent duplicates.
  insert into public.purchases(user_id, platform, product_id, transaction_id,
    original_transaction_id, environment, raw)
  values(v_order.user_id, v_order.provider, v_order.product_id, p_payment_id,
    v_order.id::text, p_environment, p_raw)
  on conflict (platform, transaction_id) do nothing
  returning true into v_granted;
  v_granted := coalesce(v_granted, false);
  if v_granted then
    if v_order.product_snapshot->>'kind' = 'coins' then
      v_total := (v_order.product_snapshot->>'coins')::int +
                 (v_order.product_snapshot->>'bonus_coins')::int;
      update public.profiles set coins = coins + v_total where id = v_order.user_id;
      insert into public.coin_transactions(user_id, amount, reason, ref)
      values(v_order.user_id, v_total, 'purchase', v_order.product_id);
    else
      update public.profiles
      set vip_until = greatest(coalesce(vip_until, now()), now()) +
          make_interval(days => (v_order.product_snapshot->>'vip_days')::int)
      where id = v_order.user_id;
    end if;
  end if;

  return (public._payment_order_json(v_order)::jsonb
          || jsonb_build_object('granted', v_granted))::json;
end;
$$;

create or replace function public._payment_order_json(o public.payment_orders) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'order_id', o.id,
    'status', o.status,
    'product_id', o.product_id,
    'product', o.product_snapshot,
    'amount_kopecks', o.amount_kopecks,
    'payment_url', case when o.status in ('new', 'pending') then o.payment_url end,
    'created_at', o.created_at,
    'paid_at', o.paid_at,
    'coins', p.coins,
    'vip_until', p.vip_until,
    'is_vip', coalesce(p.vip_until > now(), false))
  from (select 1) as one
  left join public.profiles p on p.id = o.user_id
$$;
