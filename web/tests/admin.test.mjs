// Admin panel: «Приложение» (app builds, maintenance) and «Удаление аккаунтов».
// The server checks is_admin() and the confirmation email (backend/tests/admin-app-ops.sql);
// these tests cover what the page sends and shows.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import test from 'node:test';
import { parseHTML } from 'linkedom';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tick = async () => { for (let i = 0; i < 8; i++) await new Promise(setImmediate); };
// objects made inside the page's vm context have that context's prototypes
const plain = (value) => JSON.parse(JSON.stringify(value));

const config = (over = {}) => ({
  min_build: { ios: 8, android: 8 },
  latest_build: { ios: 10, android: 10 },
  store_urls: { ios: 'https://apps.apple.com/app/id6830851184', android: 'https://play.google.com/store/apps/details?id=com.dramaru.app' },
  maintenance: { enabled: false, message: '' },
  ...over,
});

async function admin(moduleName, handlers, { confirmAnswer = true } = {}) {
  const { window, document } = parseHTML(`<html><body>${readFileSync(path.join(WEB, 'src/pages/admin.html'), 'utf8')}</body></html>`);
  const calls = [];
  const confirms = [];
  window.SITE_CONFIG = { SUPABASE_URL: 'http://localhost', SUPABASE_ANON_KEY: 'test' };
  window.supabase = { createClient: () => ({
    auth: { getSession: async () => ({ data: { session: null } }) },
    rpc: async (name, params) => {
      calls.push({ name, params });
      try {
        return { data: await handlers[name](params), error: null };
      } catch (error) {
        return { data: null, error: { message: error.message } };
      }
    },
  }) };
  const context = vm.createContext({ window, document, Node: window.Node, console, URL, URLSearchParams,
    location: new URL('http://localhost/admin/'), localStorage: { getItem: () => null },
    confirm: (text) => { confirms.push(text); return confirmAnswer; } });
  const modules = new Map();
  const load = (file) => {
    if (!modules.has(file)) modules.set(file, new vm.SourceTextModule(readFileSync(file, 'utf8'), { context, identifier: file }));
    return modules.get(file);
  };
  const entry = load(path.join(WEB, 'src/assets/js', `${moduleName}.js`));
  await entry.link((name, ref) => load(path.resolve(path.dirname(ref.identifier), name)));
  await entry.evaluate();
  const $ = (selector) => document.querySelector(selector);
  const submit = async (form) => { form.dispatchEvent(new window.Event('submit', { cancelable: true })); await tick(); };
  const click = async (node) => { node.dispatchEvent(new window.Event('click')); await tick(); };
  return { window, document, $, calls, confirms, submit, click, exports: entry.namespace };
}

test('app builds: loads the saved values and saves one platform', async () => {
  let saved = config();
  const p = await admin('admin-app-config', {
    admin_get_app_config: () => saved,
    admin_set_app_builds: ({ p_platform, p_latest_build, p_min_build }) => {
      saved = config({ latest_build: { ...saved.latest_build, [p_platform]: p_latest_build },
        min_build: { ...saved.min_build, [p_platform]: p_min_build } });
      return saved;
    },
  });
  p.exports.initAppConfig();
  await p.exports.loadAppConfig();
  const android = p.$('.admin-build-form[data-platform="android"]');
  assert.equal(android.querySelector('[name="latest"]').value, '10');
  assert.equal(android.querySelector('[name="min"]').value, '8');
  assert.match(p.$('#app-store-urls').textContent, /play\.google\.com/);

  // offering an update only: no warning, one call for that platform
  android.querySelector('[name="latest"]').value = '11';
  await p.submit(android);
  assert.deepEqual(plain(p.calls.at(-1)), { name: 'admin_set_app_builds', params: { p_platform: 'android', p_latest_build: 11, p_min_build: 8 } });
  assert.equal(p.confirms.length, 0);
  assert.equal(p.$('#app-saved').hidden, false);
  assert.equal(p.$('.admin-build-form[data-platform="ios"] [name="latest"]').value, '10', 'iPhone untouched');
});

test('app builds: a required update asks first; refusing sends nothing', async () => {
  const p = await admin('admin-app-config', {
    admin_get_app_config: () => config(),
    admin_set_app_builds: () => config(),
  }, { confirmAnswer: false });
  p.exports.initAppConfig();
  await p.exports.loadAppConfig();
  const ios = p.$('.admin-build-form[data-platform="ios"]');
  ios.querySelector('[name="min"]').value = '10';
  const before = p.calls.length;
  await p.submit(ios);
  assert.match(p.confirms[0], /iPhone: сборки ниже 10 перестанут работать/);
  assert.equal(p.calls.length, before, 'nothing saved without the confirmation');
});

test('app builds: a required build above the new one is refused before sending', async () => {
  const p = await admin('admin-app-config', { admin_get_app_config: () => config() });
  p.exports.initAppConfig();
  await p.exports.loadAppConfig();
  const ios = p.$('.admin-build-form[data-platform="ios"]');
  ios.querySelector('[name="min"]').value = '12';
  const before = p.calls.length;
  await p.submit(ios);
  assert.equal(p.calls.length, before);
  assert.equal(p.$('#app-error').hidden, false);
  assert.match(p.$('#app-error').textContent, /не может быть больше новой/);
});

test('maintenance: turning it on asks first and sends the message', async () => {
  let saved = config();
  const p = await admin('admin-app-config', {
    admin_get_app_config: () => saved,
    admin_set_maintenance: ({ p_enabled, p_message }) => {
      saved = config({ maintenance: { enabled: p_enabled, message: p_message.trim() } });
      return saved;
    },
  });
  p.exports.initAppConfig();
  await p.exports.loadAppConfig();
  p.$('#maintenance-enabled').checked = true;
  p.$('#maintenance-message').value = 'Вернёмся к 03:00 МСК';
  await p.submit(p.$('#maintenance-form'));
  assert.equal(p.confirms.length, 1);
  assert.deepEqual(plain(p.calls.at(-1)), { name: 'admin_set_maintenance', params: { p_enabled: true, p_message: 'Вернёмся к 03:00 МСК' } });
  // turning it off again needs no confirmation
  p.$('#maintenance-enabled').checked = false;
  await p.submit(p.$('#maintenance-form'));
  assert.equal(p.confirms.length, 1);
  assert.equal(p.calls.at(-1).params.p_enabled, false);
});

test('a server refusal is shown, not hidden', async () => {
  const p = await admin('admin-app-config', { admin_get_app_config: () => { throw new Error('FORBIDDEN'); } });
  p.exports.initAppConfig();
  await p.exports.loadAppConfig();
  assert.equal(p.$('#app-error').hidden, false);
  assert.match(p.$('#app-error').textContent, /не администратор/);
});

const pending = (over = {}) => ({
  id: '11111111-1111-4111-8111-111111111111', email: 'viewer@example.com', source: 'ios', status: 'pending',
  requested_at: new Date(Date.now() - 20 * 86400000).toISOString(),
  due_at: new Date(Date.now() + 10 * 86400000).toISOString(),
  canceled_at: null, processed_at: null, snapshot: null, account_exists: true,
  demo_account: false, admin_account: false, by_admin_processed: false, by_admin_canceled: false, ...over,
});

test('deletions: deleting needs the account email typed again', async () => {
  let items = [pending()];
  const p = await admin('admin-deletions', {
    admin_list_account_deletions: () => ({ total: items.length, items }),
    admin_process_account_deletion: () => { items = []; return { status: 'done' }; },
  });
  p.exports.initDeletions();
  await p.exports.loadDeletions();
  const card = p.$('.deletion-card');
  assert.match(card.textContent, /viewer@example\.com/);
  assert.match(card.textContent, /осталось 10 дн\./);
  const [email] = card.querySelectorAll('input');
  const remove = [...card.querySelectorAll('button')].find((b) => /навсегда/.test(b.textContent));
  assert.equal(remove.disabled, true, 'locked until the email is typed');
  email.value = 'other@example.com';
  email.dispatchEvent(new p.window.Event('input'));
  assert.equal(remove.disabled, true);
  email.value = ' Viewer@Example.com ';
  email.dispatchEvent(new p.window.Event('input'));
  assert.equal(remove.disabled, false, 'case and spaces do not matter');
  await p.click(remove);
  assert.deepEqual(plain(p.calls.find((c) => c.name === 'admin_process_account_deletion').params),
    { p_request: '11111111-1111-4111-8111-111111111111', p_confirm_email: ' Viewer@Example.com ' });
  assert.match(p.$('#deletions-saved').textContent, /viewer@example\.com удалён/);
  assert.equal(p.$('#deletions-saved').hidden, false, 'the message survives the reload');
  assert.match(p.$('#deletions-count').textContent, /Нет запросов/);
});

test('deletions: a refused demo account shows why and keeps the row', async () => {
  const p = await admin('admin-deletions', {
    admin_list_account_deletions: () => ({ total: 1, items: [pending({ demo_account: true, due_at: new Date(Date.now() - 2 * 86400000).toISOString() })] }),
    admin_process_account_deletion: () => { throw new Error('DEMO_ACCOUNT'); },
  });
  p.exports.initDeletions();
  await p.exports.loadDeletions();
  const card = p.$('.deletion-card');
  assert.match(card.textContent, /демо App Store/);
  assert.match(card.textContent, /просрочено на 2 дн\./);
  const email = card.querySelector('input');
  email.value = 'viewer@example.com';
  email.dispatchEvent(new p.window.Event('input'));
  await p.click([...card.querySelectorAll('button')].find((b) => /навсегда/.test(b.textContent)));
  assert.match(card.querySelector('.alert.error').textContent, /демо-аккаунт/);
  assert.equal(card.querySelector('.alert.error').hidden, false);
});

test('deletions: cancel asks first; done requests show the snapshot, not buttons', async () => {
  const done = pending({ id: '22222222-2222-4222-8222-222222222222', status: 'done', email: null,
    processed_at: new Date().toISOString(), by_admin_processed: true, account_exists: false,
    snapshot: { coins: 40, vip_until: '2026-12-01T00:00:00Z', paid_orders: 2, paid_kopecks: 39800 } });
  const p = await admin('admin-deletions', {
    admin_list_account_deletions: ({ p_status }) => (p_status === 'done' ? { total: 1, items: [done] } : { total: 1, items: [pending()] }),
    admin_cancel_account_deletion: () => null,
  }, { confirmAnswer: false });
  p.exports.initDeletions();
  await p.exports.loadDeletions();
  await p.click([...p.$('.deletion-card').querySelectorAll('button')].find((b) => /Отменить/.test(b.textContent)));
  assert.equal(p.confirms.length, 1);
  assert.equal(p.calls.some((c) => c.name === 'admin_cancel_account_deletion'), false, 'nothing sent without the confirmation');

  for (const option of p.$('#deletions-filter').querySelectorAll('option')) option.toggleAttribute('selected', option.value === 'done');
  assert.equal(p.$('#deletions-filter').value, 'done');
  p.$('#deletions-filter').dispatchEvent(new p.window.Event('change'));
  await tick();
  const card = p.$('.deletion-card');
  assert.match(card.textContent, /Почта удалена вместе с аккаунтом/);
  assert.match(card.textContent, /монет: 40, ВИП до 1 декабря 2026, оплат: 2 на 398/);
  assert.match(card.textContent, /из админ-панели/);
  assert.equal(card.querySelectorAll('button').length, 0);
});

test('deletions: server text is shown as text, never as markup', async () => {
  const p = await admin('admin-deletions', {
    admin_list_account_deletions: () => ({ total: 1, items: [pending({ email: '<img src=x onerror=alert(1)>@example.com', source: '<b>x</b>' })] }),
  });
  p.exports.initDeletions();
  await p.exports.loadDeletions();
  assert.equal(p.document.querySelectorAll('.deletion-card img, .deletion-card b').length, 0);
  assert.match(p.$('.deletion-card h3').textContent, /<img src=x/);
});
