// Real local Edge Functions + PostgreSQL; only the explicit local bank fixture
// is accepted. Never sends requests to T-Bank and never touches real accounts.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { createHash, randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createClient } from '@supabase/supabase-js';

const root = fileURLToPath(new URL('../', import.meta.url));
const output = execFileSync(root + 'node_modules/.bin/supabase', ['status', '-o', 'env'],
  { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
const env = name => output.match(new RegExp('^' + name + '="?([^"\\n]*)"?$', 'm'))?.[1];
const url = env('API_URL');
assert.equal(url, 'http://127.0.0.1:54321');
const localEnv = readFileSync(root + 'supabase/functions/.env.local', 'utf8');
assert.match(localEnv, /^TKASSA_TERMINAL_KEY=["']?LocalTestDEMO["']?$/m);
assert.match(localEnv, /^TKASSA_PASSWORD=["']?local-test-password["']?$/m);
assert.match(localEnv, /^TKASSA_CHECKOUT_ENABLED=["']?demo["']?$/m,
  'chạy lại npm run setup:local rồi npm run functions (bán hàng mặc định tạm dừng)');
const key = env('PUBLISHABLE_KEY') || env('ANON_KEY');
const options = { auth: { persistSession: false, autoRefreshToken: false } };
const service = createClient(url, env('SERVICE_ROLE_KEY'), options);
const publicClient = createClient(url, key, options);
const marker = randomUUID();
const coinsProduct = 'test-tkassa-coins-' + marker;
const vipProduct = 'test-tkassa-vip-' + marker;
const users = [];
const orders = [];
const checked = async promise => {
  const { data, error } = await promise;
  if (error) throw new Error(error.message);
  return data;
};
const wallet = async client => checked(client.rpc('get_my_wallet'));
const state = async id => checked(service.from('payment_orders').select('*').eq('id', id).single());
const init = async (client, body, method = 'POST') => {
  const session = (await client.auth.getSession()).data.session;
  return fetch(url + '/functions/v1/tkassa-init', { method,
    headers: { apikey: key, Authorization: `Bearer ${session?.access_token ?? ''}`, 'Content-Type': 'application/json' },
    ...(method === 'POST' ? { body: JSON.stringify(body) } : {}),
  });
};
async function customer(suffix) {
  const email = `tkassa-${marker}-${suffix}@dramaru.test`;
  const password = 'Fixture-' + randomUUID();
  const result = await checked(service.auth.admin.createUser({ email, password,
    email_confirm: true, app_metadata: { demo_account: true, test_fixture: true } }));
  users.push(result.user.id);
  await checked(service.auth.admin.updateUserById(result.user.id, { password }));
  const client = createClient(url, key, options);
  await checked(client.auth.signInWithPassword({ email, password }));
  return client;
}
async function order(client, product = coinsProduct) {
  const row = await checked(client.rpc('create_payment_order', { p_product_id: product }));
  orders.push(row.order_id);
  const paymentId = String(1000000000000n + BigInt('0x' + randomUUID().replaceAll('-', '').slice(0, 12)));
  await checked(service.rpc('record_payment_event', { p_order_id: row.order_id,
    p_status: 'pending', p_provider_status: 'NEW', p_payment_id: paymentId }));
  return { ...row, paymentId };
}
async function notify(order, changes = {}, tokenOverride) {
  const payload = { TerminalKey: 'LocalTestDEMO', OrderId: order.order_id,
    PaymentId: order.paymentId, Amount: order.amount_kopecks, Status: 'CONFIRMED',
    Success: true, ErrorCode: '0', ...changes };
  const signed = { ...payload, Password: 'local-test-password' };
  const token = createHash('sha256').update(Object.keys(signed).sort()
    .map(name => String(signed[name])).join('')).digest('hex');
  payload.Token = tokenOverride ?? token;
  return fetch(url + '/functions/v1/tkassa-notify', { method: 'POST',
    headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(payload) });
}
async function notified(order, changes) {
  const response = await notify(order, changes);
  assert.equal(response.status, 200, await response.clone().text());
  assert.equal(await response.text(), 'OK');
}

try {
  await checked(service.from('store_products').insert([
    { id: coinsProduct, kind: 'coins', title: '[TEST] 23 coins', coins: 20, bonus_coins: 3,
      vip_days: 0, price_rub_kopecks: 2900, is_active: true, sort_order: 999999 },
    { id: vipProduct, kind: 'vip', title: '[TEST] 7 days', vip_days: 7, coins: 0, bonus_coins: 0,
      price_rub_kopecks: 9900, is_active: true, sort_order: 999999 },
  ]));
  const a = await customer('a');
  const b = await customer('b');
  const before = (await wallet(a)).coins;
  const configuration = await init(a, { action: 'configuration' });
  assert.equal(configuration.status, 200);
  assert.deepEqual(await configuration.json(), {
    mode: 'local', automaticConfirmation: true, receiptEnabled: false,
  }, 'Run this suite only with the explicit local bank fixture, never a bank terminal');

  assert.ok((await publicClient.rpc('create_payment_order', { p_product_id: coinsProduct })).error);
  assert.ok((await a.rpc('confirm_payment_order', { p_order_id: randomUUID(),
    p_payment_id: '1', p_amount_kopecks: 2900 })).error);
  assert.equal((await init(a, {}, 'GET')).status, 405);

  const created = await init(a, { productId: coinsProduct, amount: 1, coins: 999999 });
  assert.equal(created.status, 200);
  const createdBody = await created.json();
  orders.push(createdBody.orderId);
  assert.equal(createdBody.status, 'paid');
  assert.equal(createdBody.order.amount_kopecks, 2900, 'client cannot override price');
  assert.equal((await wallet(a)).coins, before + 23);
  assert.equal(await checked(b.rpc('get_payment_order', { p_order_id: createdBody.orderId })), null);
  assert.equal((await init(b, { action: 'check', orderId: createdBody.orderId })).status, 404);
  console.log('PASS: authenticated order creation uses server price; ownership and service-only grants enforced');

  const paid = await order(a);
  assert.equal((await notify(paid, {}, 'bad-signature')).status, 403);
  assert.equal((await notify(paid, { TerminalKey: 'OtherDEMO' })).status, 403);
  assert.equal((await notify(paid, { Success: false })).status, 400);
  await notified(paid, { Status: 'AUTHORIZED' });
  assert.equal((await state(paid.order_id)).status, 'pending');
  assert.equal((await wallet(a)).coins, before + 23, 'AUTHORIZED is not money received');
  await Promise.all(Array.from({ length: 6 }, () => notified(paid)));
  await notified(paid, { Status: 'REJECTED', Success: false });
  assert.equal((await state(paid.order_id)).status, 'paid');
  assert.equal((await wallet(a)).coins, before + 46, 'concurrent repeats credit once');
  assert.equal(JSON.stringify((await state(paid.order_id)).raw).includes('Token'), false);
  assert.equal((await notify(paid, { Status: 'REFUNDED', PaymentId: '999' })).status, 500);
  assert.equal((await state(paid.order_id)).status, 'paid', 'foreign PaymentId cannot refund another payment');
  console.log('PASS: invalid notifications rejected, authorized holds do not grant, concurrent confirmations credit exactly once');

  const amountMismatch = await order(a);
  await notified(amountMismatch, { Amount: 1 });
  assert.equal((await state(amountMismatch.order_id)).status, 'review');
  const idMismatch = await order(a);
  await notified(idMismatch, { PaymentId: '999' });
  assert.equal((await state(idMismatch.order_id)).status, 'review');
  assert.equal((await wallet(a)).coins, before + 46);
  const refunded = await order(a);
  await notified(refunded, { Status: 'REFUNDED' });
  await notified(refunded);
  assert.equal((await state(refunded.order_id)).status, 'refunded');
  assert.equal((await wallet(a)).coins, before + 46, 'late CONFIRMED cannot grant an already refunded order');
  console.log('PASS: amount/identity mismatch quarantined; refund-before-confirmation cannot grant benefits');

  const frozenCoins = await order(a);
  await checked(service.from('store_products').update({ coins: 999, bonus_coins: 99,
    price_rub_kopecks: 99000 }).eq('id', coinsProduct));
  await notified(frozenCoins);
  assert.equal((await wallet(a)).coins, before + 69, 'benefits frozen when order created');
  const frozenVip = await order(a, vipProduct);
  await checked(service.from('store_products').update({ vip_days: 90 }).eq('id', vipProduct));
  const time = Date.now();
  await notified(frozenVip);
  const vipUntil = Date.parse((await wallet(a)).vip_until);
  assert.ok(Math.abs(vipUntil - (time + 7 * 86400000)) < 15000);
  await notified(frozenVip);
  assert.equal(Date.parse((await wallet(a)).vip_until), vipUntil);
  const deleted = await order(b);
  await checked(service.auth.admin.deleteUser(users[1]));
  users.splice(1, 1);
  await notified(deleted);
  assert.equal((await state(deleted.order_id)).user_id, null);
  assert.equal((await state(deleted.order_id)).status, 'paid');
  await notified({ order_id: randomUUID(), paymentId: '123', amount_kopecks: 2900 });
  console.log('PASS: coin/VIP entitlements stay stable after catalog edits; deleted users and unknown orders handled safely');
} finally {
  // Payment records intentionally survive ordinary account deletion. Delete
  // ONLY records carrying these temporary product IDs before deleting users.
  await checked(service.from('purchases').delete().in('product_id', [coinsProduct, vipProduct]));
  await checked(service.from('payment_orders').delete().in('product_id', [coinsProduct, vipProduct]));
  await checked(service.from('store_products').delete().in('id', [coinsProduct, vipProduct]));
  for (const id of users) await checked(service.auth.admin.deleteUser(id));
  console.log('Cleaned all temporary T-Kassa orders, products, purchases and accounts.');
}
