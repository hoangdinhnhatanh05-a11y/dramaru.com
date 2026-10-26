-- Thanh toán bằng rúp qua T-Bank (T-Kassa, internet acquiring API v2) cho gói xu và gói VIP.
--
-- Luồng tiền:
--   1. app gọi Edge Function tkassa-init -> create_payment_order() tạo đơn cho auth.uid()
--   2. tkassa-init gọi T-Kassa Init, lưu PaymentId + PaymentURL bằng record_payment_event()
--   3. người dùng trả tiền trên trang của T-Bank
--   4. T-Bank gửi thông báo tới tkassa-notify (đã kiểm tra Token bằng mật khẩu terminal)
--      -> confirm_payment_order() đánh dấu đã trả và gọi grant_purchase() đúng một lần
--   5. app chỉ đọc trạng thái qua get_payment_order(), không bao giờ tự cộng xu.
--
-- Tài liệu T-Bank: https://developer.tbank.ru/eacq/api/init
--                  https://developer.tbank.ru/eacq/intro/developer/notification/

-- ---------------------------------------------------------------- giá bằng rúp

-- giá bán qua T-Kassa, tính bằng kopeck (99 ₽ = 9900); để trống = không bán gói này bằng rúp
alter table public.store_products
  add column price_rub_kopecks int check (price_rub_kopecks is null or price_rub_kopecks > 0);

-- GIÁ TẠM ĐỂ CHẠY THỬ: chủ app sửa giá, tên và mô tả trong Studio
-- (Table Editor > store_products) trước khi mở bán. Đổi giá không cần cập nhật app.
-- price_label chỉ là chữ hiển thị dự phòng, nhớ sửa cùng lúc với price_rub_kopecks.
-- Gói VIP bán qua T-Kassa là vé theo ngày (vip_days), KHÔNG tự gia hạn.
update public.store_products as s set
  price_rub_kopecks = v.price, title = v.title, description = v.description,
  price_label = v.label, badge = v.badge
from (values
  ('coins_100',    9900, '100 монет',    '',                                           '99 ₽',    null),
  ('coins_300',   27900, '300 монет',    'Бонус +30 монет',                            '279 ₽',   null),
  ('coins_600',   49900, '600 монет',    'Бонус +90 монет',                            '499 ₽',   'Популярный'),
  ('coins_1500', 119000, '1500 монет',   'Бонус +300 монет',                           '1 190 ₽', 'Выгоднее всего'),
  ('vip_week',    19900, 'VIP на неделю', 'Все серии без ограничений в течение 7 дней',   '199 ₽',   null),
  ('vip_month',   49900, 'VIP на месяц',  'Все серии без ограничений в течение 30 дней',  '499 ₽',   'Экономия'),
  ('vip_year',   299000, 'VIP на год',    'Все серии без ограничений в течение 365 дней', '2 990 ₽', 'Лучшая цена')
) as v (id, price, title, description, label, badge)
where s.id = v.id;

-- ---------------------------------------------------------------- giao dịch mua

-- 'tkassa': thẻ/SBP/T-Pay qua T-Bank; 'rustore': để dành cho RuStore Billing sau này
alter table public.purchases drop constraint if exists purchases_platform_check;
alter table public.purchases add constraint purchases_platform_check
  check (platform in ('ios', 'android', 'dev', 'tkassa', 'rustore'));

-- ---------------------------------------------------------------- đơn thanh toán

-- Mỗi lần người dùng bấm mua là một đơn; id của đơn chính là OrderId gửi cho T-Bank.
create table public.payment_orders (
  id                   uuid primary key default gen_random_uuid(),
  -- giữ lại đơn khi người dùng xóa tài khoản (sổ sách kế toán, đối soát với T-Bank)
  user_id              uuid references auth.users (id) on delete set null,
  product_id           text not null references public.store_products (id),
  -- giá chốt lúc tạo đơn; thông báo của T-Bank phải khớp đúng số tiền này
  amount_kopecks       int not null check (amount_kopecks > 0),
  -- new: vừa tạo | pending: đã có link thanh toán | paid: đã cộng xu / VIP
  -- failed: bị từ chối, hết hạn | canceled: đã hủy | refunded: đã hoàn tiền
  -- review: tiền đã trừ nhưng dữ liệu không khớp (số tiền, PaymentId), cần kiểm tra tay
  status               text not null default 'new'
                       check (status in ('new', 'pending', 'paid', 'failed', 'canceled', 'refunded', 'review')),
  provider             text not null default 'tkassa' check (provider in ('tkassa', 'rustore')),
  -- PaymentId của T-Bank
  provider_payment_id  text,
  -- trạng thái gốc mới nhất từ T-Bank: NEW, AUTHORIZED, CONFIRMED, REJECTED...
  provider_status      text,
  payment_url          text,
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  paid_at              timestamptz,
  -- phản hồi Init và các thông báo đã nhận, để đối soát
  raw                  jsonb,
  unique (provider, provider_payment_id)
);
create index payment_orders_user_idx on public.payment_orders (user_id, created_at desc);
create index payment_orders_open_idx on public.payment_orders (status, created_at)
  where status in ('new', 'pending', 'review');
alter table public.payment_orders enable row level security;
create policy "xem đơn thanh toán của mình" on public.payment_orders
  for select to authenticated using (user_id = (select auth.uid()));

-- Tạo đơn cho người đang đăng nhập. Gọi từ tkassa-init bằng JWT của người dùng.
-- Hóa đơn điện tử (54-FZ) được gửi tới email đã xác nhận của người mua (cũng là email đăng nhập),
-- nên tài khoản ẩn danh phải lưu tài khoản (gắn email bằng mã 6 số) trước.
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

  -- chặn bấm liên tục tạo hàng loạt đơn
  if (select count(*) from public.payment_orders
       where user_id = v_uid and created_at > now() - interval '10 minutes') >= 10 then
    raise exception 'TOO_MANY_ORDERS';
  end if;

  insert into public.payment_orders (user_id, product_id, amount_kopecks)
  values (v_uid, v_product.id, v_product.price_rub_kopecks)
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

-- trạng thái gọn để trả cho app (kèm ví, để app cập nhật số xu / hạn VIP ngay)
create or replace function public._payment_order_json(o public.payment_orders) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'order_id', o.id,
    'status', o.status,
    'product_id', o.product_id,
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

-- app hỏi trạng thái đơn của chính mình (null nếu không phải đơn của mình)
create or replace function public.get_payment_order(p_order_id uuid) returns json
language sql stable security definer set search_path = '' as $$
  select public._payment_order_json(o)
  from public.payment_orders o
  where o.id = p_order_id and o.user_id = auth.uid()
$$;

-- Ghi nhận mọi trạng thái KHÁC "đã trả tiền": có link thanh toán, bị từ chối, hết hạn, hoàn tiền...
-- Chỉ Edge Function (service_role) gọi. Không bao giờ đặt 'paid' ở đây, và đơn đã trả tiền
-- không bị lùi về pending/failed khi thông báo đến không theo thứ tự.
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

  update public.payment_orders o set
    status = case
      when o.status in ('paid', 'review') and p_status = 'refunded' then 'refunded'
      when o.status in ('paid', 'review', 'refunded') then o.status
      -- chưa từng trả tiền thì "hoàn tiền" nghĩa là hủy
      when p_status = 'refunded' then 'canceled'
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

-- T-Bank báo CONFIRMED (tiền đã trừ): đánh dấu đã trả và cộng xu / gia hạn VIP đúng một lần.
-- Chỉ Edge Function (service_role) gọi, sau khi đã kiểm tra Token của thông báo
-- hoặc đã hỏi lại T-Bank bằng GetState. Gọi lại nhiều lần vẫn an toàn.
create or replace function public.confirm_payment_order(
  p_order_id uuid, p_payment_id text, p_amount_kopecks bigint,
  p_environment text default null, p_raw jsonb default null)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_order public.payment_orders;
  v_reason text;
  v_grant json;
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

  -- grant_purchase tự chặn cộng trùng theo (platform, transaction_id) = ('tkassa', PaymentId);
  -- gói VIP không có ngày hết hạn từ cửa hàng nên được cộng thêm vip_days vào vip_until
  v_grant := public.grant_purchase(
    v_order.user_id, v_order.provider, v_order.product_id, p_payment_id,
    v_order.id::text, null, p_environment, p_raw);

  return (public._payment_order_json(v_order)::jsonb
          || jsonb_build_object('granted', v_grant -> 'granted'))::json;
end;
$$;

revoke execute on function public._payment_order_json(public.payment_orders) from public, anon, authenticated;
revoke execute on function public.create_payment_order(text) from public, anon;
revoke execute on function public.get_payment_order(uuid) from public, anon;
revoke execute on function public.record_payment_event(uuid, text, text, text, text, jsonb)
  from public, anon, authenticated;
revoke execute on function public.confirm_payment_order(uuid, text, bigint, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.create_payment_order(text) to authenticated;
grant execute on function public.get_payment_order(uuid) to authenticated;
grant execute on function public.record_payment_event(uuid, text, text, text, text, jsonb) to service_role;
grant execute on function public.confirm_payment_order(uuid, text, bigint, text, jsonb) to service_role;
