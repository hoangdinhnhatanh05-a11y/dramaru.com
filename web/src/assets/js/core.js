// Shared by every page: config, the Supabase client, safe DOM building, formatting, errors.
//
// Security rules for all page scripts:
// - data from the API or the URL is put on the page only with textContent (h() below), never innerHTML;
// - the browser gets only the public anon key; prices, orders and VIP are decided by the server;
// - redirects go only to paths on this site (safeNext) or to the T-Bank payment form (isPaymentUrl).
import { disableBrowserPush, syncPushIdentity } from './push-client.js';
import { initTelemetry, perfNow, recordRpcMetric } from './telemetry.js';

export const cfg = window.SITE_CONFIG;

export const sb = window.supabase.createClient(cfg.SUPABASE_URL, cfg.SUPABASE_ANON_KEY, {
  auth: {
    persistSession: true,
    autoRefreshToken: true,
    // the site never receives tokens in links (no magic links, no OAuth)
    detectSessionInUrl: false,
  },
});

initTelemetry(cfg, sb);

export const $ = (selector, root = document) => root.querySelector(selector);

// h('p', { class: 'x' }, 'text', h('a', { href: '/' }, 'link')): children are text or nodes
export function h(tag, attrs = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(attrs)) {
    if (value === false || value == null) continue;
    if (key === 'class') node.className = value;
    else if (key === 'dataset') Object.assign(node.dataset, value);
    else if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
    else node.setAttribute(key, value === true ? '' : String(value));
  }
  for (const child of children.flat()) {
    if (child == null || child === false) continue;
    node.append(child instanceof Node ? child : document.createTextNode(String(child)));
  }
  return node;
}

// replaceChildren that skips null/false like h() does (replaceChildren itself would print "null")
export function fill(node, ...children) {
  node.replaceChildren(...children.flat().filter((child) => child != null && child !== false));
}

export function show(node, text) {
  if (text !== undefined) node.textContent = text;
  node.hidden = false;
}

export function hide(node) {
  node.hidden = true;
}

// ------------------------------------------------------------------ formatting

const rub = new Intl.NumberFormat('ru-RU', { style: 'currency', currency: 'RUB', minimumFractionDigits: 0, maximumFractionDigits: 2 });
export const formatRub = (kopecks) => rub.format(kopecks / 100);

export function perDay(kopecks, days) {
  if (!days) return '';
  const value = kopecks / 100 / days;
  const digits = value < 10 ? 1 : 0;
  return `≈ ${value.toLocaleString('ru-RU', { maximumFractionDigits: digits })} ₽ в день`;
}

const dateFmt = new Intl.DateTimeFormat('ru-RU', { day: 'numeric', month: 'long', year: 'numeric' });
const dateTimeFmt = new Intl.DateTimeFormat('ru-RU', { day: 'numeric', month: 'long', year: 'numeric', hour: '2-digit', minute: '2-digit' });
// "30 октября 2026" without the trailing "г.", so sentences can end with their own period
export const formatDate = (iso) => dateFmt.format(new Date(iso)).replace(/\s*г\.$/, '');
export const formatDateTime = (iso) => dateTimeFmt.format(new Date(iso));

export function daysLeft(iso) {
  return Math.max(0, Math.ceil((new Date(iso) - Date.now()) / 86400000));
}

// ------------------------------------------------------------------ navigation

// ?next=... after login: only a path on this site ("/vip/?plan=x"), never "//evil.example" or "https://...".
// The check runs on the parsed result too: "/.//evil.example" and "/%2e//evil.example" normalise to
// "//evil.example", which a browser would treat as another host.
export function safeNext(value, fallback = '/account/') {
  if (typeof value !== 'string' || !value.startsWith('/') || value.startsWith('//') || value.includes('\\')) return fallback;
  try {
    const url = new URL(value, location.origin);
    if (url.origin !== location.origin || url.pathname.startsWith('//')) return fallback;
    return url.pathname + url.search;
  } catch {
    return fallback;
  }
}

export const loginUrl = (next) => `/login/?next=${encodeURIComponent(next)}`;

export { isPaymentUrl } from './payment-url.js';

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// ------------------------------------------------------------------ session

// The signed-in account from the local session, or null. An anonymous (guest) session does not count:
// buying needs an account with an e-mail for the receipt.
export async function sessionUser() {
  const { data: { session } } = await sb.auth.getSession();
  const user = session?.user;
  return user && !user.is_anonymous ? user : null;
}

// Same, but asks the server (the account may have been deleted or signed out elsewhere).
// Throws when the server cannot be reached, so being offline never looks like being signed out.
export async function verifiedUser() {
  const { data: { session } } = await sb.auth.getSession();
  if (!session) return null;
  const { data: { user }, error } = await sb.auth.getUser();
  if (error && (!error.status || error.name === 'AuthRetryableFetchError')) throw error;
  if (error || !user || user.is_anonymous) return null;
  return user;
}

// signs out this browser only: "global" would also sign the user out of the app on their phone too
export async function signOutHere() {
  if (cfg.WEB_PUSH_ENABLED) {
    let timeout;
    try { await Promise.race([disableBrowserPush(sb).catch(() => {}),new Promise(resolve => { timeout = setTimeout(resolve,2000); })]); }
    finally { clearTimeout(timeout); }
  }
  await sb.auth.signOut({ scope: 'local' }).catch(() => {});
}

if (cfg.WEB_PUSH_ENABLED) sb.auth.onAuthStateChange?.((_event, session) => {
  syncPushIdentity(session?.user?.is_anonymous ? null : session?.user?.id ?? null).catch(() => {});
});

function currentTab() {
  const path = location.pathname;
  if (path === '/') return 'home';
  if (path.startsWith('/catalog') || path.startsWith('/zhanry')) {
    const sort = new URLSearchParams(location.search).get('sort');
    return sort === 'new' || sort === 'top' ? sort : 'catalog';
  }
  if (path.startsWith('/vip')) return 'vip';
  if (path.startsWith('/my')) return 'my';
  if (path.startsWith('/search')) return 'search';
  return '';
}

function paintAccountLink(user) {
  const link = $('[data-account-link]');
  if (!link) return;
  const signedIn = Boolean(user && !user.is_anonymous);
  link.textContent = signedIn ? 'Профиль' : 'Войти';
  link.href = signedIn ? '/account/' : '/login/';
}

let headerAuthWired = false;

export async function initHeader() {
  const tab = currentTab();
  for (const a of document.querySelectorAll('[data-tab]')) {
    if (a.dataset.tab !== tab) continue;
    a.setAttribute('aria-current', 'page');
    // On phones the tab row scrolls sideways; bring the active tab fully into view without moving the page.
    const bar = a.closest('.tabs');
    const overflow = bar ? a.getBoundingClientRect().right - bar.getBoundingClientRect().right : 0;
    if (overflow > 0) bar.scrollLeft += overflow;
  }
  paintAccountLink(await sessionUser());
  // Signing in or out without a full page load must not leave a stale "Войти"/"Профиль" link.
  if (!headerAuthWired) {
    headerAuthWired = true;
    sb.auth.onAuthStateChange?.((_event, session) => paintAccountLink(session?.user ?? null));
  }
}

// ------------------------------------------------------------------ API

export async function loadProducts(kinds) {
  const { data, error } = await sb.from('store_products')
    .select('id, kind, title, description, coins, bonus_coins, vip_days, price_rub_kopecks, badge, sort_order')
    .in('kind', kinds)
    .not('price_rub_kopecks', 'is', null)
    .order('sort_order');
  if (error) throw error;
  return data ?? [];
}

// throws the PostgREST error with its HTTP status (401 = the session is no longer valid)
export async function rpc(name, params) {
  const started = perfNow();
  try {
    const { data, error, status } = await sb.rpc(name, params);
    recordRpcMetric(name, perfNow() - started, Boolean(error && (!status || status >= 500)));
    if (error) throw Object.assign(error, { status });
    return data;
  } catch (err) {
    if (err && !('status' in err)) recordRpcMetric(name, perfNow() - started, true);
    throw err;
  }
}

// Server-side consent log (152-FZ art. 9 part 3: the operator must be able to prove consent).
// Never blocks the user: a missing function (backend not migrated yet) or a network error is ignored.
export async function recordConsent(type, version) {
  const { error } = await sb.rpc('record_consent', { p_type: type, p_version: version, p_source: 'web', p_granted: true });
  if (error) console.warn('record_consent', type, error.code ?? error.message);
}

// The local session was rejected by the server (account deleted, signed out everywhere): drop it and
// log in again. Without dropping it, the login page would see the old session and send the user back.
export async function relogin(next) {
  await signOutHere();
  location.assign(loginUrl(next));
}

// Calls an Edge Function. On failure throws an Error whose .code is the function's own error code
// (ACCOUNT_REQUIRED, TOO_MANY_ORDERS...) or NETWORK.
export async function callFunction(name, body) {
  const { data, error } = await sb.functions.invoke(name, { body });
  if (!error) return data;
  let code = 'NETWORK';
  const response = error.context;
  if (response && typeof response.json === 'function') {
    const payload = await response.json().catch(() => null);
    code = typeof payload?.error === 'string' ? payload.error : `HTTP_${response.status}`;
  }
  const e = new Error(code);
  e.code = code;
  throw e;
}

// ------------------------------------------------------------------ errors

const CYRILLIC = /[А-Яа-яЁё]/;

// Russian text for an Auth error (codes: https://supabase.com/docs/guides/auth/debugging/error-codes).
export function authErrorText(error) {
  const code = error?.code;
  const status = error?.status;
  if (code === 'otp_expired') return 'Неверный или устаревший код. Проверьте код или запросите новый.';
  if (code === 'email_address_invalid' || code === 'validation_failed') return 'Проверьте адрес электронной почты.';
  if (code === 'over_email_send_rate_limit' || code === 'over_request_rate_limit') {
    return 'Слишком много попыток. Подождите немного и попробуйте снова.';
  }
  if (code === 'email_address_not_authorized' || code === 'email_provider_disabled') {
    return 'Не удалось отправить письмо на этот адрес. Попробуйте другой адрес или напишите в поддержку.';
  }
  if (code === 'signup_disabled') return 'Регистрация временно недоступна. Попробуйте позже.';
  if (typeof error?.message === 'string' && CYRILLIC.test(error.message) && error.message.length < 200) return error.message;
  if (status === 429) return 'Слишком много попыток. Подождите немного и попробуйте снова.';
  if (!status || error?.name === 'AuthRetryableFetchError') return 'Нет связи с сервером. Проверьте интернет и попробуйте снова.';
  return 'Что-то пошло не так. Попробуйте ещё раз.';
}

export const NETWORK_TEXT = 'Нет связи с сервером. Проверьте интернет и попробуйте снова.';
