// Tạo đơn thanh toán bằng rúp qua T-Bank (T-Kassa) cho gói xu / VIP và trả link trang thanh toán.
//
// App / trang web gửi lên (kèm JWT của tài khoản đã lưu bằng email; hóa đơn 54-FZ gửi tới email đó):
//   { productId }                  -> { orderId, paymentUrl, status: 'pending', order }
//   { action: 'check', orderId }   -> hỏi lại T-Bank (GetState) khi thông báo về chậm,
//                                     trả { orderId, paymentUrl, status, order }
//   { action: 'configuration' }    -> mode/automaticConfirmation/receiptEnabled;
//                                     only non-secret checkout presentation data
// order có dạng giống get_payment_order() (kèm số xu và hạn VIP mới nhất).
//
// App không gửi giá: giá, quyền mua và người nhận hóa đơn do create_payment_order() quyết định;
// xu / VIP chỉ được cộng trong confirm_payment_order() khi T-Bank xác nhận đã trừ tiền.
// Trên iOS app ở chế độ "reader": không có nút mua, không gọi function này.
//
// Biến môi trường: xem supabase/functions/env.tkassa.example
//   TKASSA_CHECKOUT_ENABLED=true -> bán thật (chỉ terminal рабочий); =demo -> chỉ terminal DEMO;
//   để trống hoặc giá trị khác -> tạm dừng, không tạo đơn mới (CHECKOUT_PAUSED).
//   TKASSA_DEV_AUTOCONFIRM=true -> CHỈ dùng khi chạy thử trên máy: không gọi T-Bank, đơn được
//   xác nhận đã trả ngay qua đúng confirm_payment_order(). Chỉ chấp nhận bộ thông tin
//   LocalTestDEMO/local-test-password trên rest-api-test; DEMO thật vẫn phải gọi ngân hàng.

import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2.45.4';
import { withEdgeTelemetry } from '../_shared/telemetry.ts';
import {
  applyPaymentStatus,
  buildReceipt,
  checkoutBlockReason,
  checkoutMode,
  isUuid,
  isTkassaPaymentUrl,
  paymentPayloadForStorage,
  type TkassaConfig,
  tkassaConfig,
  tkassaEnvironment,
  tkassaOk,
  tkassaRequest,
  validateTkassaConfig,
} from '../_shared/tkassa.ts';

class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

const admin = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  { auth: { persistSession: false } },
);

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      'Content-Type': 'application/json',
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
    },
  });

// errors raised by the SQL functions -> HTTP status for the app
const DB_ERRORS: Record<string, number> = {
  NOT_AUTHENTICATED: 401,
  ACCOUNT_REQUIRED: 403,
  CONTACT_REQUIRED: 403,
  PRODUCT_NOT_FOUND: 400,
  TOO_MANY_ORDERS: 429,
};

const dbError = (message: string) => new HttpError(DB_ERRORS[message] ?? 500, message);

type Order = {
  order_id: string;
  amount_kopecks: number;
  product_id: string;
  title: string;
  email: string;
};

async function orderState(asUser: SupabaseClient, orderId: string) {
  const { data, error } = await asUser.rpc('get_payment_order', { p_order_id: orderId });
  if (error) throw dbError(error.message);
  if (!data) throw new HttpError(404, 'ORDER_NOT_FOUND');
  return {
    orderId,
    paymentUrl: data.payment_url ?? null,
    status: data.status,
    order: data,
  };
}

// Người mua chỉ thấy CHECKOUT_PAUSED; lý do cấu hình (vd. terminal DEMO khi bán thật) chỉ ghi vào log.
function assertCheckoutOpen(cfg: TkassaConfig) {
  const reason = checkoutBlockReason(checkoutMode(), cfg);
  if (!reason) return;
  if (reason !== 'CHECKOUT_PAUSED') console.error('tkassa-init: checkout blocked:', reason);
  throw new HttpError(503, 'CHECKOUT_PAUSED');
}

async function createPayment(cfg: TkassaConfig, asUser: SupabaseClient, userId: string, productId: string) {
  assertCheckoutOpen(cfg);
  validateTkassaConfig(cfg);

  const { data, error } = await asUser.rpc('create_payment_order', { p_product_id: productId });
  if (error) throw dbError(error.message);
  const order = data as Order;

  if (cfg.devAutoconfirm) {
    // local testing only: same confirm path as a real CONFIRMED notification
    await applyPaymentStatus(admin, {
      orderId: order.order_id,
      paymentId: `dev-${order.order_id}`,
      status: 'CONFIRMED',
      success: true,
      amount: order.amount_kopecks,
      environment: 'Local',
      raw: { dev: true, productId: order.product_id },
    });
    return await orderState(asUser, order.order_id);
  }

  const fail = async (providerStatus: string, raw: unknown, error: string) => {
    await admin.rpc('record_payment_event', {
      p_order_id: order.order_id,
      p_status: 'failed',
      p_provider_status: providerStatus,
      p_raw: raw,
    });
    return new HttpError(502, error);
  };

  const withOrder = (url: string) => url.replaceAll('{orderId}', order.order_id);
  const init = await tkassaRequest(cfg, 'Init', {
    Amount: order.amount_kopecks,
    OrderId: order.order_id,
    // shown on the payment form and in the SBP bank app (max 140 chars there)
    Description: order.title.slice(0, 140),
    // one-stage: CONFIRMED (money taken) comes without a separate Confirm call
    PayType: 'O',
    Language: 'ru',
    ...(cfg.notifyUrl ? { NotificationURL: cfg.notifyUrl } : {}),
    ...(cfg.successUrl ? { SuccessURL: withOrder(cfg.successUrl) } : {}),
    ...(cfg.failUrl ? { FailURL: withOrder(cfg.failUrl) } : {}),
    DATA: { userId, productId: order.product_id },
    ...(cfg.sendReceipt
      ? {
        Receipt: buildReceipt(
          cfg,
          { name: order.title, amountKopecks: order.amount_kopecks },
          { email: order.email },
        ),
      }
      : {}),
  }).catch(async (e) => {
    // network / TLS (see TKASSA_CA_CERTS) / timeout: the user never gets a payment link; if T-Bank
    // did create the payment and it is somehow paid, the notification still confirms the order
    console.error('tkassa-init: Init request', order.order_id, e);
    throw await fail('INIT_UNREACHABLE', { error: String(e) }, 'TKASSA_UNAVAILABLE');
  });

  if (!tkassaOk(init) || !isTkassaPaymentUrl(init.PaymentURL) ||
    !/^\d{1,20}$/.test(String(init.PaymentId ?? '')) ||
    init.TerminalKey !== cfg.terminalKey || init.OrderId !== order.order_id ||
    Number(init.Amount) !== order.amount_kopecks) {
    console.error('tkassa-init: invalid Init response', order.order_id, init.ErrorCode);
    throw await fail('INIT_ERROR', paymentPayloadForStorage(init), 'TKASSA_INIT_FAILED');
  }

  const { error: saveError } = await admin.rpc('record_payment_event', {
    p_order_id: order.order_id,
    p_status: 'pending',
    p_provider_status: init.Status ?? 'NEW',
    p_payment_id: String(init.PaymentId),
    p_payment_url: init.PaymentURL,
    p_raw: paymentPayloadForStorage(init),
  });
  if (saveError) throw new HttpError(500, saveError.message);
  return await orderState(asUser, order.order_id);
}

// The notification may be late or unreachable (local machine): ask T-Bank directly.
async function checkPayment(cfg: TkassaConfig, asUser: SupabaseClient, userId: string, orderId: string) {
  if (!isUuid(orderId)) throw new HttpError(400, 'BAD_REQUEST');
  const { data: order } = await admin.from('payment_orders')
    .select('id, status, provider_payment_id')
    .eq('id', orderId).eq('user_id', userId).maybeSingle();
  if (!order) throw new HttpError(404, 'ORDER_NOT_FOUND');

  const open = ['new', 'pending', 'failed'].includes(order.status);
  if (open && order.provider_payment_id && cfg.terminalKey && cfg.password && !cfg.devAutoconfirm) {
    validateTkassaConfig(cfg);
    const state = await tkassaRequest(cfg, 'GetState', { PaymentId: order.provider_payment_id });
    if (tkassaOk(state) && state.Status && String(state.OrderId) === orderId &&
      state.TerminalKey === cfg.terminalKey && String(state.PaymentId) === order.provider_payment_id) {
      await applyPaymentStatus(admin, {
        orderId,
        paymentId: String(state.PaymentId ?? order.provider_payment_id),
        status: state.Status,
        success: state.Success,
        amount: state.Amount,
        environment: tkassaEnvironment(cfg),
        raw: paymentPayloadForStorage(state),
      });
    } else {
      console.warn('tkassa-init: GetState response rejected', orderId, state.ErrorCode);
    }
  }
  return await orderState(asUser, orderId);
}

Deno.serve(withEdgeTelemetry('tkassa-init', admin, async (req) => {
  if (req.method === 'OPTIONS') return json({});
  if (req.method !== 'POST') return json({ error: 'METHOD_NOT_ALLOWED' }, 405);
  try {
    const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
    if (!jwt) throw new HttpError(401, 'NOT_AUTHENTICATED');
    const { data: { user } } = await admin.auth.getUser(jwt);
    if (!user) throw new HttpError(401, 'NOT_AUTHENTICATED');

    // runs the SQL functions as this user, so auth.uid() decides whose order it is
    const asUser = createClient(
      Deno.env.get('SUPABASE_URL')!,
      Deno.env.get('SUPABASE_ANON_KEY')!,
      {
        global: { headers: { Authorization: `Bearer ${jwt}` } },
        auth: { persistSession: false },
      },
    );

    const body = await req.json().catch(() => ({}));
    if (!body || typeof body !== 'object' || Array.isArray(body)) throw new HttpError(400, 'BAD_REQUEST');
    const cfg = tkassaConfig();

    if (body.action === 'configuration') {
      assertCheckoutOpen(cfg);
      validateTkassaConfig(cfg);
      return json({
        mode: cfg.devAutoconfirm ? 'local' : tkassaEnvironment(cfg) === 'Test' ? 'demo' : 'live',
        automaticConfirmation: cfg.devAutoconfirm,
        receiptEnabled: cfg.sendReceipt && !cfg.devAutoconfirm,
      });
    }
    if (body.action === 'check') {
      return json(await checkPayment(cfg, asUser, user.id, String(body.orderId ?? '')));
    }
    if (typeof body.productId !== 'string' || !body.productId) throw new HttpError(400, 'BAD_REQUEST');
    return json(await createPayment(cfg, asUser, user.id, body.productId));
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    console.error('tkassa-init', e);
    return json({ error: (e as Error).message }, status);
  }
}));
