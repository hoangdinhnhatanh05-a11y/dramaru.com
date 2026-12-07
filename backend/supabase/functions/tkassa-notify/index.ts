// Nhận thông báo trạng thái thanh toán từ T-Bank (NotificationURL gửi trong Init).
//
// Không dùng JWT ([functions.tkassa-notify] verify_jwt = false): thay vào đó mọi thông báo phải
// có Token đúng, tính bằng mật khẩu terminal (TKASSA_PASSWORD), và đúng TerminalKey của mình.
// CONFIRMED -> confirm_payment_order() cộng xu / gia hạn VIP đúng một lần;
// các trạng thái khác chỉ được ghi lại (record_payment_event).
//
// T-Bank chỉ coi là đã nhận khi được trả HTTP 200 với nội dung đúng "OK"; nếu không sẽ gửi lại
// mỗi giờ trong 24 giờ, rồi mỗi ngày trong một tháng. Vì vậy lỗi tạm thời (database) trả 500
// để được gửi lại, còn thông báo không thuộc về đơn nào của mình thì vẫn trả OK.
// https://developer.tbank.ru/eacq/intro/developer/notification/

import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
import { withEdgeTelemetry } from '../_shared/telemetry.ts';
import {
  applyPaymentStatus,
  isUuid,
  parseLossless,
  paymentPayloadForStorage,
  tkassaConfig,
  tkassaEnvironment,
  verifyTkassaToken,
} from '../_shared/tkassa.ts';

const admin = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  { auth: { persistSession: false } },
);

const reply = (body: string, status = 200) =>
  new Response(body, { status, headers: { 'Content-Type': 'text/plain' } });

Deno.serve(withEdgeTelemetry('tkassa-notify', admin, async (req) => {
  if (req.method !== 'POST') return reply('METHOD_NOT_ALLOWED', 405);

  const cfg = tkassaConfig();
  if (!cfg.terminalKey || !cfg.password) {
    console.error('tkassa-notify: TKASSA_TERMINAL_KEY / TKASSA_PASSWORD are not set');
    return reply('NOT_CONFIGURED', 500);
  }

  let params: Record<string, unknown>;
  let raw: Record<string, unknown>;
  try {
    const text = await req.text();
    params = parseLossless(text);
    raw = paymentPayloadForStorage(params);
  } catch {
    return reply('BAD_REQUEST', 400);
  }

  if (!(await verifyTkassaToken(params, cfg.password))) {
    console.warn('tkassa-notify: invalid token', params.OrderId, params.Status);
    return reply('INVALID_TOKEN', 403);
  }
  if (params.TerminalKey !== cfg.terminalKey) {
    console.warn('tkassa-notify: other terminal', params.TerminalKey);
    return reply('WRONG_TERMINAL', 403);
  }

  const orderId = String(params.OrderId ?? '');
  const status = String(params.Status ?? '');
  const paymentId = params.PaymentId == null ? '' : String(params.PaymentId);
  // card binding, fiscal receipt notifications and payments not created by tkassa-init
  if (!isUuid(orderId) || !status || !paymentId) {
    console.log('tkassa-notify: ignored', orderId, status, params.NotificationType ?? '');
    return reply('OK');
  }

  if (status === 'CONFIRMED' && params.Success !== true) return reply('BAD_REQUEST', 400);

  try {
    const result = await applyPaymentStatus(admin, {
      orderId,
      paymentId,
      status,
      success: params.Success,
      amount: params.Amount,
      environment: tkassaEnvironment(cfg),
      raw,
    });
    console.log('tkassa-notify', orderId, status, '->', result?.status, result?.reason ?? '');
    return reply('OK');
  } catch (e) {
    const message = (e as Error).message;
    if (message === 'ORDER_NOT_FOUND') {
      console.warn('tkassa-notify: unknown order', orderId, status);
      return reply('OK');
    }
    console.error('tkassa-notify', orderId, status, e);
    return reply('ERROR', 500);
  }
}));
