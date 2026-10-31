// Exercises the real bank gateway with a DEMO terminal only. No card details,
// payment authorization, or wallet changes. Cancel only our own unpaid probe.
import {
  isTkassaPaymentUrl, tkassaConfig, tkassaOk, tkassaRequest, validateTkassaConfig,
} from '../supabase/functions/_shared/tkassa.ts';

const cfg = tkassaConfig();
validateTkassaConfig(cfg);
if (!cfg.terminalKey.endsWith('DEMO') || cfg.terminalKey === 'LocalTestDEMO' || cfg.devAutoconfirm) {
  throw new Error('A real DEMO terminal with automatic confirmation disabled is required');
}
const orderId = 'dramaru-' + crypto.randomUUID().replaceAll('-', '').slice(0, 24);
const report: Record<string, unknown> = {
  orderId, terminalIsDemo: true, automaticConfirmation: false,
  endpoint: cfg.apiUrl, walletModified: false, complete: false, cleanupVerified: false,
  operations: [],
};
const output = Deno.args[0] ?? '/tmp/dramaru-tkassa-demo-probe.json';
const save = () => Deno.writeTextFile(output, JSON.stringify(report, null, 2) + '\n', { mode: 0o600 });
const record = async (method: string, result: Record<string, unknown>) => {
  // Message/Details may echo credentials. Never print or save them.
  (report.operations as unknown[]).push({ method, success: result.Success,
    errorCode: result.ErrorCode, status: result.Status });
  await save();
};
let paymentId: string | undefined;
let phase = 'CheckOrder';
try {
  const absent = await tkassaRequest(cfg, 'CheckOrder', { OrderId: orderId });
  await record(phase, absent);
  if (absent.Success || String(absent.ErrorCode) !== '335') throw new Error('UNEXPECTED_NEW_ORDER_RESPONSE');
  phase = 'Init';
  const created = await tkassaRequest(cfg, 'Init', {
    OrderId: orderId, Amount: 100, PayType: 'O', Language: 'ru',
    Description: 'Проверка интеграции DramaRU DEMO, без оплаты',
  });
  await record(phase, created);
  if (!tkassaOk(created) || !/^\d{1,20}$/.test(String(created.PaymentId ?? ''))) {
    throw new Error('DEMO_INIT_REJECTED');
  }
  paymentId = String(created.PaymentId);
  report.paymentId = paymentId;
  report.paymentUrlValid = isTkassaPaymentUrl(created.PaymentURL);
  if (typeof created.PaymentURL === 'string') {
    try {
      const paymentUrl = new URL(created.PaymentURL);
      report.paymentUrlOrigin = paymentUrl.origin;
    } catch { report.paymentUrlOrigin = 'invalid'; }
  }
  await save();
  if (created.OrderId !== orderId || created.TerminalKey !== cfg.terminalKey || Number(created.Amount) !== 100) {
    throw new Error('DEMO_INIT_IDENTITY_MISMATCH');
  }
  phase = 'GetState';
  const state = await tkassaRequest(cfg, 'GetState', { PaymentId: paymentId });
  await record(phase, state);
  if (!tkassaOk(state) || state.OrderId !== orderId || state.TerminalKey !== cfg.terminalKey ||
    String(state.PaymentId) !== paymentId || Number(state.Amount) !== 100 ||
    !['NEW', 'FORM_SHOWED'].includes(String(state.Status))) {
    throw new Error('PROBE_NOT_AN_UNPAID_SESSION');
  }
  phase = 'Cancel';
  const canceled = await tkassaRequest(cfg, 'Cancel', { PaymentId: paymentId,
    Amount: 100, ExternalRequestId: crypto.randomUUID() });
  await record(phase, canceled);
  phase = 'GetStateAfterCancel';
  const final = await tkassaRequest(cfg, 'GetState', { PaymentId: paymentId });
  await record(phase, final);
  report.cleanupVerified = tkassaOk(canceled) && tkassaOk(final) && final.Status === 'CANCELED' &&
    final.OrderId === orderId && final.TerminalKey === cfg.terminalKey && String(final.PaymentId) === paymentId;
  report.complete = report.cleanupVerified && report.paymentUrlValid;
} catch (error) {
  report.failurePhase = phase;
  report.errorType = error instanceof Error ? error.name : 'UnknownError';
  // Only our fixed error codes, never arbitrary bank/network messages.
  const code = error instanceof Error ? error.message : '';
  if (/^[A-Z][A-Z0-9_]+$/.test(code)) report.errorCode = code;
} finally {
  await save();
  console.log(JSON.stringify(report, null, 2));
}
if (!report.complete) Deno.exit(1);
