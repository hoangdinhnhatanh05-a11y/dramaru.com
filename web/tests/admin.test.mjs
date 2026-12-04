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

async function admin(moduleName, handlers, { confirmAnswer = true, mfa = {} } = {}) {
  const { window, document } = parseHTML(`<html><body>${readFileSync(path.join(WEB, 'src/pages/admin.html'), 'utf8')}</body></html>`);
  const calls = [];
  const confirms = [];
  window.SITE_CONFIG = { SUPABASE_URL: 'http://localhost', SUPABASE_ANON_KEY: 'test' };
  const mfaCall = (name) => async (params) => {
    calls.push({ name: `mfa.${name}`, params });
    try {
      return { data: await mfa[name](params), error: null };
    } catch (error) {
      return { data: null, error: { message: error.message, code: error.code ?? error.message } };
    }
  };
  window.supabase = { createClient: () => ({
    auth: {
      getSession: async () => ({ data: { session: null } }),
      mfa: Object.fromEntries(['listFactors', 'enroll', 'unenroll', 'challengeAndVerify'].map((n) => [n, mfaCall(n)])),
    },
    rpc: async (name, params) => {
      calls.push({ name, params });
      try {
        return { data: await handlers[name](params), error: null };
      } catch (error) {
        return { data: null, error: { message: error.message, code: error.code } };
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

// ---------------------------------------------------------------- second sign-in step

const gate = (p) => p.exports.adminGate();

test('2FA: an aal2 admin session goes straight in; other accounts are refused', async () => {
  let session = { admin: true, aal: 'aal2' };
  const p = await admin('admin-mfa', { admin_session: () => session });
  assert.equal(await gate(p), 'ready');
  assert.equal(p.calls.some((c) => c.name.startsWith('mfa.')), false);
  session = { admin: false, aal: 'aal2' };
  assert.equal(await gate(p), 'not_admin');
  assert.equal(p.$('#admin-mfa').hidden, true);
});

test('2FA: a server without the migration does not ask for a code', async () => {
  const p = await admin('admin-mfa', {
    admin_session: () => { throw Object.assign(new Error('Could not find the function'), { code: 'PGRST202' }); },
  });
  assert.equal(await gate(p), 'ready');
});

test('2FA: an enrolled admin enters the code; a wrong code is explained', async () => {
  let accept = false;
  const p = await admin('admin-mfa', { admin_session: () => ({ admin: true, aal: 'aal1' }) }, {
    mfa: {
      listFactors: () => ({ all: [{ id: 'f1', factor_type: 'totp', status: 'verified' }], totp: [{ id: 'f1', factor_type: 'totp', status: 'verified' }] }),
      challengeAndVerify: () => { if (!accept) throw new Error('mfa_verification_failed'); return { access_token: 'aal2' }; },
    },
  });
  let result = null;
  gate(p).then((r) => { result = r; });
  await tick();
  assert.equal(p.$('#admin-mfa').hidden, false);
  assert.equal(p.$('#mfa-enroll').hidden, true, 'no QR code once enrolled');
  assert.match(p.$('#mfa-title').textContent, /Код из приложения/);
  assert.equal(p.calls.some((c) => c.name === 'mfa.enroll'), false);

  p.$('#mfa-code').value = '12 34';
  await p.submit(p.$('#mfa-form'));
  assert.match(p.$('#mfa-error').textContent, /6 цифр/);
  assert.equal(p.calls.some((c) => c.name === 'mfa.challengeAndVerify'), false, 'nothing sent for a short code');

  p.$('#mfa-code').value = '000000';
  await p.submit(p.$('#mfa-form'));
  assert.match(p.$('#mfa-error').textContent, /Неверный код/);
  assert.equal(result, null);

  accept = true;
  p.$('#mfa-code').value = '123 456';
  await p.submit(p.$('#mfa-form'));
  assert.deepEqual(plain(p.calls.filter((c) => c.name === 'mfa.challengeAndVerify').at(-1).params), { factorId: 'f1', code: '123456' });
  assert.equal(result, 'ready');
  assert.equal(p.$('#admin-mfa').hidden, true);
});

test('2FA: the first time, a QR code to add DramaRU; an unconfirmed old one is removed', async () => {
  const p = await admin('admin-mfa', { admin_session: () => ({ admin: true, aal: 'aal1' }) }, {
    mfa: {
      listFactors: () => ({ all: [{ id: 'stale', factor_type: 'totp', status: 'unverified' }], totp: [] }),
      unenroll: () => ({ id: 'stale' }),
      enroll: () => ({ id: 'new', type: 'totp', totp: { qr_code: 'data:image/svg+xml;utf-8,<svg></svg>', secret: 'JBSWY3DPEHPK3PXP', uri: 'otpauth://totp/x' } }),
      challengeAndVerify: () => ({ access_token: 'aal2' }),
    },
  });
  let result = null;
  gate(p).then((r) => { result = r; });
  await tick();
  assert.deepEqual(plain(p.calls.find((c) => c.name === 'mfa.unenroll').params), { factorId: 'stale' });
  assert.deepEqual(plain(p.calls.find((c) => c.name === 'mfa.enroll').params), { factorType: 'totp', issuer: 'DramaRU', friendlyName: 'DramaRU admin' });
  assert.equal(p.$('#mfa-enroll').hidden, false);
  assert.match(p.$('#mfa-qr').getAttribute('src'), /^data:image\/svg\+xml/);
  assert.equal(p.$('#mfa-secret').textContent, 'JBSWY3DPEHPK3PXP');
  assert.match(p.$('#mfa-title').textContent, /Защитите вход/);
  p.$('#mfa-code').value = '654321';
  await p.submit(p.$('#mfa-form'));
  assert.deepEqual(plain(p.calls.find((c) => c.name === 'mfa.challengeAndVerify').params), { factorId: 'new', code: '654321' });
  assert.equal(result, 'ready');
});

test('2FA: Auth without TOTP enabled says what to switch on', async () => {
  const p = await admin('admin-mfa', { admin_session: () => ({ admin: true, aal: 'aal1' }) }, {
    mfa: {
      listFactors: () => ({ all: [{ id: 'f1', factor_type: 'totp', status: 'verified' }], totp: [{ id: 'f1', factor_type: 'totp', status: 'verified' }] }),
      challengeAndVerify: () => { throw new Error('mfa_totp_verify_not_enabled'); },
    },
  });
  gate(p);
  await tick();
  p.$('#mfa-code').value = '123456';
  await p.submit(p.$('#mfa-form'));
  assert.match(p.$('#mfa-error').textContent, /GOTRUE_MFA_TOTP_VERIFY_ENABLED/);
});

// ---------------------------------------------------------------- push campaigns

test('push: loads stats, warns and masks preview for 18+ drama, blocks ios-only 18+', async () => {
  const catalog = [
    { id: 'd-16', title: 'Секрет миллиардера', is_published: true, age_rating: 16 },
    { id: 'd-18', title: 'Взрослая тайна', is_published: true, age_rating: 18 },
  ];
  let campaigns = [];
  const p = await admin('admin-push', {
    admin_push_stats: () => ({ ios: 12, ios_reco: 10, android: 8, android_reco: 7, web: 3, web_reco: 2 }),
    admin_list_push_campaigns: () => campaigns,
    admin_create_push_campaign: ({ p_title, p_body, p_drama_id, p_audience }) => {
      const c = { id: 'c-1', title: p_title, body: p_body, drama_id: p_drama_id, audience: p_audience, status: 'queued', target_count: 19, sent_count: 0, pending_count: 19, failed_count: 0, created_at: new Date().toISOString() };
      campaigns = [c];
      return { id: 'c-1', status: 'queued', target_count: 19, mobile_targets: 17, web_targets: 2, is_adult: false };
    },
    admin_cancel_push_campaign: () => { campaigns[0].status = 'canceled'; return { id: 'c-1', status: 'canceled', canceled_jobs: 19 }; },
  });
  p.exports.initPush(() => catalog);
  await p.exports.loadPush();
  assert.match(p.$('#push-stats').textContent, /12/);
  assert.match(p.$('#push-stats').textContent, /8/);

  // Selecting 18+ drama shows warning and masks lock-screen preview.
  for (const opt of p.$('#push-drama').querySelectorAll('option')) opt.toggleAttribute('selected', opt.value === 'd-18');
  p.$('#push-drama').dispatchEvent(new p.window.Event('change'));
  assert.equal(p.$('#push-adult-warn').hidden, false);
  assert.ok(!p.$('#push-preview-title').textContent.includes('Взрослая тайна'));

  // iOS-only for 18+ drama is refused client-side before sending.
  for (const opt of p.$('#push-audience').querySelectorAll('option')) opt.toggleAttribute('selected', opt.value === 'ios');
  await p.submit(p.$('#push-campaign-form'));
  assert.equal(p.calls.some((c) => c.name === 'admin_create_push_campaign'), false);
  assert.match(p.$('#push-admin-error').textContent, /18\+/);

  // Switch to 16+ drama and all devices, submit and then cancel.
  for (const opt of p.$('#push-drama').querySelectorAll('option')) opt.toggleAttribute('selected', opt.value === 'd-16');
  for (const opt of p.$('#push-audience').querySelectorAll('option')) opt.toggleAttribute('selected', opt.value === 'all');
  p.$('#push-drama').dispatchEvent(new p.window.Event('change'));
  assert.equal(p.$('#push-adult-warn').hidden, true);
  assert.match(p.$('#push-preview-title').textContent, /Секрет миллиардера/);
  await p.submit(p.$('#push-campaign-form'));
  assert.equal(p.calls.some((c) => c.name === 'admin_create_push_campaign'), true);
  assert.match(p.$('#push-admin-saved').textContent, /19 устройств/);

  const cancelBtn = [...p.$('#push-campaigns-body').querySelectorAll('button')].find((b) => /Отменить/.test(b.textContent));
  assert.ok(cancelBtn);
  await p.click(cancelBtn);
  assert.equal(p.calls.some((c) => c.name === 'admin_cancel_push_campaign'), true);
});
