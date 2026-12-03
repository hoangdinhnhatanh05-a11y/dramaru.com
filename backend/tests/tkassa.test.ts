import assert from 'node:assert/strict';
import {
  applyPaymentStatus, buildReceipt, checkoutBlockReason, checkoutMode, isTkassaPaymentUrl, parseLossless,
  paymentPayloadForStorage, tkassaConfig, tkassaEnvironment, tkassaRequest,
  tkassaToken, validateTkassaConfig, verifyTkassaToken,
} from '../supabase/functions/_shared/tkassa.ts';

const config = (changes: Record<string, string> = {}) => tkassaConfig((key) => ({
  TKASSA_TERMINAL_KEY: '1234567890DEMO', TKASSA_PASSWORD: 'demo-password',
  TKASSA_NOTIFY_URL: 'https://api.example.ru/functions/v1/tkassa-notify',
  ...changes,
} as Record<string, string>)[key]);

Deno.test('Token matches the official T-Bank notification vector', async () => {
  const payload = { TerminalKey: '1234567890DEMO', OrderId: '000000', Success: true,
    Status: 'AUTHORIZED', PaymentId: '0000000', ErrorCode: '0', Amount: '1111',
    CardId: '000000', Pan: '200000******0000', ExpDate: '1111', RebillId: '000000' };
  const token = await tkassaToken(payload, '11111111111');
  assert.equal(token, '1c0964277d0213349243065a0d5b838b8e90d2d25f740d0f2767836e710e80c8');
  assert.equal(await verifyTkassaToken({ ...payload, Token: token }, '11111111111'), true);
  assert.equal(await verifyTkassaToken({ ...payload, Amount: '1112', Token: token }, '11111111111'), false);
});

Deno.test('nested payloads, Token and nulls do not change the signature', async () => {
  const payload = { Amount: 9900, Success: true, OrderId: 'order' };
  assert.equal(await tkassaToken(payload, 'password'), await tkassaToken({ ...payload,
    Token: 'ignored', Receipt: { Email: 'fixture@example.test' }, DATA: ['a'], Null: null }, 'password'));
});

Deno.test('bank identifiers retain every digit when reading JSON', () => {
  const result = parseLossless('{"PaymentId":90071992547409931234,"Amount":9900,"Success":true}');
  assert.equal(result.PaymentId, '90071992547409931234');
  assert.equal(result.Amount, '9900');
  assert.equal(result.Success, true);
  assert.throws(() => parseLossless('[]'));
  assert.throws(() => parseLossless('null'));
});

Deno.test('DEMO terminal on the main gateway is still Test', () => {
  assert.equal(tkassaEnvironment(config()), 'Test');
  assert.equal(tkassaEnvironment(config({ TKASSA_TERMINAL_KEY: 'real-terminal' })), 'Production');
});

Deno.test('checkout is paused unless explicitly enabled', () => {
  const mode = (value?: string) => checkoutMode((key) =>
    key === 'TKASSA_CHECKOUT_ENABLED' ? value : undefined);
  assert.equal(mode(undefined), 'paused');
  assert.equal(mode(''), 'paused');
  assert.equal(mode('false'), 'paused');
  assert.equal(mode('yes'), 'paused');
  assert.equal(mode(' TRUE '), 'live');
  assert.equal(mode('demo'), 'demo');
  assert.equal(checkoutBlockReason('paused', config({ TKASSA_TERMINAL_KEY: 'real-terminal' })), 'CHECKOUT_PAUSED');
});

Deno.test('live checkout refuses DEMO terminals and the test gateway (PAY-3)', () => {
  const live = config({ TKASSA_TERMINAL_KEY: 'real-terminal' });
  assert.equal(checkoutBlockReason('live', live), null);
  assert.equal(checkoutBlockReason('live', config()), 'LIVE_CHECKOUT_REQUIRES_PRODUCTION_TERMINAL');
  assert.equal(checkoutBlockReason('live', config({ TKASSA_TERMINAL_KEY: 'real-terminal',
    TKASSA_API_URL: 'https://rest-api-test.tinkoff.ru' })), 'LIVE_CHECKOUT_REQUIRES_PRODUCTION_TERMINAL');
  assert.equal(checkoutBlockReason('live', config({ TKASSA_API_URL: 'https://rest-api-test.tinkoff.ru',
    TKASSA_TERMINAL_KEY: 'LocalTestDEMO', TKASSA_PASSWORD: 'local-test-password',
    TKASSA_DEV_AUTOCONFIRM: 'true' })), 'LIVE_CHECKOUT_REQUIRES_PRODUCTION_TERMINAL');
});

Deno.test('demo checkout accepts only DEMO terminals', () => {
  assert.equal(checkoutBlockReason('demo', config()), null);
  assert.equal(checkoutBlockReason('demo', config({ TKASSA_TERMINAL_KEY: 'real-terminal' })),
    'DEMO_CHECKOUT_REQUIRES_DEMO_TERMINAL');
});

Deno.test('poll-only operation is limited to DEMO terminals', () => {
  validateTkassaConfig(config({ TKASSA_NOTIFY_URL: '', TKASSA_DEMO_POLL_ONLY: 'true' }));
  assert.throws(() => validateTkassaConfig(config({ TKASSA_NOTIFY_URL: '' })), /NOTIFY_URL_REQUIRED/);
  assert.throws(() => validateTkassaConfig(config({ TKASSA_TERMINAL_KEY: 'real-terminal',
    TKASSA_DEMO_POLL_ONLY: 'true' })), /REQUIRES_DEMO/);
});

Deno.test('only the explicit local fixture may auto-confirm', () => {
  assert.throws(() => validateTkassaConfig(config({ TKASSA_DEV_AUTOCONFIRM: 'true' })), /NOT_LOCAL/);
  validateTkassaConfig(config({ TKASSA_API_URL: 'https://rest-api-test.tinkoff.ru',
    TKASSA_TERMINAL_KEY: 'LocalTestDEMO', TKASSA_PASSWORD: 'local-test-password',
    TKASSA_DEV_AUTOCONFIRM: 'true' }));
});

Deno.test('bank endpoints and notification URLs are validated before creating orders', () => {
  for (const url of ['https://rest-api-test.evil.test', 'http://securepay.tinkoff.ru',
    'https://securepay.tinkoff.ru/elsewhere']) {
    assert.throws(() => validateTkassaConfig(config({ TKASSA_API_URL: url })), /API_URL_INVALID/);
  }
  for (const url of ['http://api.example.ru/hook', 'https://127.0.0.1/hook',
    'https://192.168.1.2/hook', 'https://api.example.ru:8443/hook', 'bad-url']) {
    assert.throws(() => validateTkassaConfig(config({ TKASSA_NOTIFY_URL: url })), /NOTIFY_URL_INVALID/);
  }
});

Deno.test('only HTTPS bank payment links are accepted', () => {
  assert.equal(isTkassaPaymentUrl('https://securepayments.tinkoff.ru/payment/123'), true);
  assert.equal(isTkassaPaymentUrl('https://pay.tbank.ru/payment/123'), true);
  assert.equal(isTkassaPaymentUrl('https://pay.tbank-online.com/payment/123'), true);
  for (const url of ['http://securepay.tinkoff.ru/123', 'https://tinkoff.ru.evil.test',
    'https://tinkoff.ru@evil.test', 'https://pay.tbank-online.com.evil.test/123', 'javascript:alert(1)', null]) {
    assert.equal(isTkassaPaymentUrl(url), false);
  }
});

Deno.test('requests are signed, never send Password, and do not follow redirects', async () => {
  const cfg = config();
  const fetcher = (async (url, init) => {
    assert.equal(url, 'https://securepay.tinkoff.ru/v2/GetState');
    assert.equal(init?.redirect, 'error');
    const body = JSON.parse(String(init?.body));
    assert.equal(body.Password, undefined);
    assert.equal(await verifyTkassaToken(body, cfg.password), true);
    return Response.json({ Success: true, ErrorCode: '0', PaymentId: '123' });
  }) as typeof fetch;
  assert.equal((await tkassaRequest(cfg, 'GetState', { PaymentId: '123' }, fetcher)).Success, true);
});

Deno.test('an HTTP failure is not accepted even with a success-shaped JSON body', async () => {
  await assert.rejects(tkassaRequest(config(), 'GetState', { PaymentId: '123' },
    (() => Promise.resolve(Response.json({ Success: true, ErrorCode: '0' }, { status: 500 }))) as typeof fetch),
    /TKASSA_HTTP_500/);
});

Deno.test('receipt matches the server amount and selected fiscal format', () => {
  const receipt = buildReceipt(config(), { name: '100 монет', amountKopecks: 9900 }, { email: 'fixture@example.test' });
  const line = (receipt.Items as Record<string, unknown>[])[0];
  assert.equal(line.Price, 9900); assert.equal(line.Amount, 9900);
  assert.equal(line.Quantity, 1); assert.equal(line.MeasurementUnit, 'шт');
  assert.equal((buildReceipt(config({ TKASSA_FFD_VERSION: '1.05' }),
    { name: 'VIP', amountKopecks: 19900 }, { email: 'fixture@example.test' }).Items as Record<string, unknown>[])[0].MeasurementUnit, undefined);
});

Deno.test('tokens and passwords are never copied into the payment audit payload', () => {
  assert.deepEqual(paymentPayloadForStorage({ Token: 'signature', Password: 'secret', PaymentId: '123' }), { PaymentId: '123' });
});

Deno.test('only CONFIRMED with boolean Success=true reaches the fulfilment RPC', async () => {
  const calls: { name: string; params: unknown }[] = [];
  const admin = { rpc: (name: string, params: unknown) => {
    calls.push({ name, params }); return Promise.resolve({ data: {}, error: null });
  } } as unknown as Parameters<typeof applyPaymentStatus>[0];
  const payment = { orderId: 'order', paymentId: '123', status: 'CONFIRMED', amount: '9900', environment: 'Test', raw: {} };
  for (const success of [false, undefined, 'true']) {
    await assert.rejects(applyPaymentStatus(admin, { ...payment, success }), /INVALID_PAYMENT_SUCCESS/);
  }
  assert.equal(calls.length, 0);
  await applyPaymentStatus(admin, { ...payment, status: 'AUTHORIZED', success: true });
  assert.equal(calls.pop()?.name, 'record_payment_event');
  await applyPaymentStatus(admin, { ...payment, success: true });
  assert.equal(calls.pop()?.name, 'confirm_payment_order');
});
