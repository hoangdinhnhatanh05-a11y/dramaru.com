// Full local API -> bank DEMO -> GetState check. The bank session is never paid.
// Only this run's temporary user/product/order are removed after cancellation.
import assert from 'node:assert/strict';
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
import {
  isTkassaPaymentUrl, tkassaConfig, tkassaOk, tkassaRequest, validateTkassaConfig,
} from '../supabase/functions/_shared/tkassa.ts';

const cfg = tkassaConfig();
validateTkassaConfig(cfg);
assert.ok(cfg.terminalKey.endsWith('DEMO') && cfg.terminalKey !== 'LocalTestDEMO');
assert.equal(cfg.devAutoconfirm, false);
const root = new URL('../', import.meta.url);
const status = await new Deno.Command(new URL('node_modules/.bin/supabase', root), {
  args: ['status', '-o', 'env'], cwd: root, stdout: 'piped', stderr: 'piped',
}).output();
assert.ok(status.success, 'Local Supabase is required');
const text = new TextDecoder().decode(status.stdout);
const setting = (name: string) => text.match(new RegExp('^' + name + '="?([^"\\n]*)"?$', 'm'))?.[1];
const url = setting('API_URL');
assert.equal(url, 'http://127.0.0.1:54321');
const key = setting('PUBLISHABLE_KEY') || setting('ANON_KEY');
assert.ok(key && setting('SERVICE_ROLE_KEY'));
const options = { auth: { persistSession: false, autoRefreshToken: false } };
const service = createClient(url, setting('SERVICE_ROLE_KEY')!, options);
const client = createClient(url, key, options);
const marker = crypto.randomUUID();
const productId = 'test-bank-demo-' + marker;
const report: Record<string, unknown> = {
  complete: false, terminalIsDemo: true, realMoney: false,
  bankCanceled: false, fixturesRemoved: false, steps: [],
};
const output = '/tmp/dramaru-tkassa-demo-app-probe.json';
let userId: string | undefined;
let orderId: string | undefined;
let paymentId: string | undefined;
let phase = 'setup';
let initialCoins: number | undefined;
const checked = async <R extends { data: unknown; error: unknown }>(promise: PromiseLike<R>): Promise<R['data']> => {
  const { data, error } = await promise;
  if (error) throw new Error('LOCAL_API_FAILED');
  return data;
};
const record = async (step: string) => {
  (report.steps as string[]).push(step);
  await Deno.writeTextFile(output, JSON.stringify(report, null, 2) + '\n', { mode: 0o600 });
};
const call = async (body: Record<string, unknown>) => {
  const result = await client.functions.invoke('tkassa-init', { body });
  if (result.error) {
    const context = result.error.context;
    report.httpStatus = context instanceof Response ? context.status : null;
    if (context instanceof Response) {
      const response = await context.clone().json().catch(() => ({}));
      if (typeof response.error === 'string' && /^[A-Z][A-Z0-9_]+$/.test(response.error)) {
        report.apiError = response.error;
      }
    }
    throw new Error('CHECKOUT_API_FAILED');
  }
  return result.data;
};
const cancelOwnUnpaidSession = async () => {
  assert.ok(paymentId && orderId);
  const state = await tkassaRequest(cfg, 'GetState', { PaymentId: paymentId });
  assert.ok(tkassaOk(state));
  assert.equal(state.TerminalKey, cfg.terminalKey);
  assert.equal(state.OrderId, orderId);
  assert.equal(String(state.PaymentId), paymentId);
  if (state.Status !== 'CANCELED') {
    assert.ok(['NEW', 'FORM_SHOWED'].includes(String(state.Status)), 'Only our unpaid probe can be canceled');
    assert.equal(Number(state.Amount), 2900);
    const canceled = await tkassaRequest(cfg, 'Cancel', {
      PaymentId: paymentId, Amount: 2900, ExternalRequestId: crypto.randomUUID(),
    });
    assert.ok(tkassaOk(canceled));
  }
  const final = await tkassaRequest(cfg, 'GetState', { PaymentId: paymentId });
  assert.ok(tkassaOk(final) && final.Status === 'CANCELED');
  assert.equal(String(final.PaymentId), paymentId);
  report.bankCanceled = true;
};
try {
  await checked(service.from('store_products').insert({ id: productId, kind: 'coins',
    title: '[DEMO] Проверка DramaRU без оплаты', coins: 20, bonus_coins: 3,
    price_rub_kopecks: 2900, is_active: true, sort_order: 999999 }));
  const email = 'bank-demo-' + marker + '@dramaru.test';
  const password = 'Test-' + crypto.randomUUID();
  const created = await checked(service.auth.admin.createUser({ email, password, email_confirm: true,
    app_metadata: { demo_account: true, test_fixture: true } }));
  userId = created.user!.id;
  await checked(service.auth.admin.updateUserById(userId, { password }));
  await checked(client.auth.signInWithPassword({ email, password }));
  initialCoins = (await checked(client.rpc('get_my_wallet'))).coins;
  const configuration = await call({ action: 'configuration' });
  assert.equal(configuration.mode, 'demo');
  assert.equal(configuration.automaticConfirmation, false);

  phase = 'InitThroughDramaRU';
  const order = await call({ productId });
  orderId = order.orderId;
  assert.equal(order.status, 'pending', 'Bank DEMO must not auto-confirm');
  assert.ok(isTkassaPaymentUrl(order.paymentUrl));
  assert.equal(order.order.amount_kopecks, 2900);
  assert.equal(order.order.product.coins + order.order.product.bonus_coins, 23);
  const stored = await checked(service.from('payment_orders').select('provider_payment_id,raw')
    .eq('id', orderId!).single());
  assert.ok(stored);
  assert.equal(stored.raw.new.TerminalKey, cfg.terminalKey);
  paymentId = stored.provider_payment_id;
  report.orderId = orderId; report.paymentId = paymentId;
  report.paymentUrlOrigin = new URL(order.paymentUrl).origin;
  await record('DramaRU Init returned a bank payment form and a pending order');

  phase = 'GetStateThroughDramaRU';
  assert.equal((await call({ action: 'check', orderId })).status, 'pending');
  assert.equal((await checked(client.rpc('get_my_wallet'))).coins, initialCoins);
  await record('GetState kept the unpaid order pending; no wallet credit');

  phase = 'CancelOwnUnpaidSession';
  await cancelOwnUnpaidSession();
  assert.equal((await call({ action: 'check', orderId })).status, 'canceled');
  assert.equal((await checked(client.rpc('get_my_wallet'))).coins, initialCoins);
  await record('Bank cancellation reached the DramaRU order through GetState');
  report.complete = true;
} catch (error) {
  report.failurePhase = phase;
  report.errorType = error instanceof Error ? error.name : 'UnknownError';
  const message = error instanceof Error ? error.message : '';
  if (/^[A-Z][A-Z0-9_]+$/.test(message)) report.errorCode = message;
} finally {
  if (paymentId && !report.bankCanceled) {
    try { await cancelOwnUnpaidSession(); } catch { report.cleanupRequiresReview = true; }
  }
  // Failed creation may leave only a local failed order. Keep fixtures if bank
  // cleanup is uncertain, so a human can reconcile with the saved report.
  if (!paymentId || report.bankCanceled) {
    await checked(service.from('purchases').delete().eq('product_id', productId));
    await checked(service.from('payment_orders').delete().eq('product_id', productId));
    await checked(service.from('store_products').delete().eq('id', productId));
    if (userId) await checked(service.auth.admin.deleteUser(userId));
    report.fixturesRemoved = true;
  }
  await Deno.writeTextFile(output, JSON.stringify(report, null, 2) + '\n', { mode: 0o600 });
  console.log(JSON.stringify(report, null, 2));
}
if (!report.complete || !report.fixturesRemoved) Deno.exit(1);
