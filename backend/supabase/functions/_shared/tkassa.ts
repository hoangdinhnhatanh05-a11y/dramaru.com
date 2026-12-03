// Hàm dùng chung cho thanh toán qua T-Bank internet acquiring (T-Kassa) API v2:
// chữ ký Token, gọi Init / GetState, hóa đơn điện tử 54-FZ và cập nhật đơn trong database.
//
// Tài liệu chính thức (OpenAPI: https://developer.tbank.ru/schemas/eacq/openapi.yaml):
//   Token:       https://developer.tbank.ru/eacq/intro/developer/token
//   Init:        https://developer.tbank.ru/eacq/api/init
//   GetState:    https://developer.tbank.ru/eacq/api/get-state
//   Thông báo:   https://developer.tbank.ru/eacq/intro/developer/notification/
//   Trạng thái:  https://developer.tbank.ru/eacq/intro/developer/operation-statuses
//   Chứng chỉ:   https://developer.tbank.ru/eacq/intro/certificates/migration-russian-trusted-ca
//
// File này không đọc biến môi trường khi được import, để chạy kiểm thử được bằng node/deno.

import type { SupabaseClient } from 'npm:@supabase/supabase-js@2.45.4';

export const TKASSA_PRODUCTION_URL = 'https://securepay.tinkoff.ru';
export const TKASSA_TEST_URL = 'https://rest-api-test.tinkoff.ru';

export type TkassaConfig = {
  terminalKey: string;
  password: string;
  apiUrl: string;
  notifyUrl: string;
  successUrl: string;
  failUrl: string;
  taxation: string;
  tax: string;
  paymentObject: string;
  ffdVersion: string;
  sendReceipt: boolean;
  caCerts: string[];
  devAutoconfirm: boolean;
  demoPollOnly: boolean;
};

export function tkassaConfig(
  env: (name: string) => string | undefined = (name) => Deno.env.get(name),
): TkassaConfig {
  const get = (name: string, fallback = '') => (env(name) ?? '').trim() || fallback;
  return {
    terminalKey: get('TKASSA_TERMINAL_KEY'),
    password: get('TKASSA_PASSWORD'),
    apiUrl: get('TKASSA_API_URL', TKASSA_PRODUCTION_URL).replace(/\/+$/, ''),
    notifyUrl: get('TKASSA_NOTIFY_URL'),
    successUrl: get('TKASSA_SUCCESS_URL'),
    failUrl: get('TKASSA_FAIL_URL'),
    taxation: get('TKASSA_TAXATION', 'usn_income'),
    tax: get('TKASSA_TAX', 'none'),
    paymentObject: get('TKASSA_PAYMENT_OBJECT', 'service'),
    ffdVersion: get('TKASSA_FFD_VERSION', '1.2'),
    sendReceipt: get('TKASSA_SEND_RECEIPT', 'true') !== 'false',
    caCerts: splitPem(get('TKASSA_CA_CERTS')),
    devAutoconfirm: get('TKASSA_DEV_AUTOCONFIRM') === 'true',
    demoPollOnly: get('TKASSA_DEMO_POLL_ONLY') === 'true',
  };
}

export function tkassaEnvironment(cfg: TkassaConfig): string {
  return cfg.terminalKey.endsWith('DEMO') || cfg.apiUrl === TKASSA_TEST_URL ? 'Test' : 'Production';
}

// TKASSA_CHECKOUT_ENABLED quyết định có tạo đơn mới hay không; mặc định là tạm dừng:
//   true  -> bán thật: chỉ chấp nhận terminal рабочий (không đuôi DEMO, không rest-api-test)
//   demo  -> thử với terminal DEMO / bộ giá trị chạy thử trên máy; không nhận terminal thật
//   khác (để trống, false, gõ sai) -> tạm dừng, tkassa-init trả CHECKOUT_PAUSED
export type CheckoutMode = 'live' | 'demo' | 'paused';

export function checkoutMode(
  env: (name: string) => string | undefined = (name) => Deno.env.get(name),
): CheckoutMode {
  const value = (env('TKASSA_CHECKOUT_ENABLED') ?? '').trim().toLowerCase();
  return value === 'true' ? 'live' : value === 'demo' ? 'demo' : 'paused';
}

// Lý do không được tạo đơn với cấu hình này, hoặc null nếu được. Bán thật bằng terminal DEMO
// (thẻ thử công khai) sẽ cộng VIP/xu thật, nên chế độ live chỉ nhận terminal Production (PAY-3).
export function checkoutBlockReason(mode: CheckoutMode, cfg: TkassaConfig): string | null {
  if (mode === 'paused') return 'CHECKOUT_PAUSED';
  const environment = tkassaEnvironment(cfg);
  if (mode === 'live' && environment !== 'Production') return 'LIVE_CHECKOUT_REQUIRES_PRODUCTION_TERMINAL';
  if (mode === 'demo' && environment !== 'Test') return 'DEMO_CHECKOUT_REQUIRES_DEMO_TERMINAL';
  return null;
}

export function validateTkassaConfig(cfg: TkassaConfig): void {
  if (![TKASSA_PRODUCTION_URL, TKASSA_TEST_URL].includes(cfg.apiUrl)) {
    throw new Error('TKASSA_API_URL_INVALID');
  }
  if (cfg.devAutoconfirm) {
    // A real DEMO terminal must contact the bank too. Only the known local
    // fixture is allowed to pretend a payment succeeded.
    if (cfg.apiUrl !== TKASSA_TEST_URL || cfg.terminalKey !== 'LocalTestDEMO' ||
      cfg.password !== 'local-test-password') throw new Error('DEV_AUTOCONFIRM_NOT_LOCAL');
    return;
  }
  if (!cfg.terminalKey || !cfg.password) throw new Error('TKASSA_NOT_CONFIGURED');
  if (cfg.demoPollOnly && !cfg.terminalKey.endsWith('DEMO')) {
    throw new Error('DEMO_POLL_ONLY_REQUIRES_DEMO_TERMINAL');
  }
  if (!cfg.notifyUrl && !cfg.demoPollOnly) throw new Error('TKASSA_NOTIFY_URL_REQUIRED');
  if (cfg.notifyUrl) {
    let url: URL;
    try { url = new URL(cfg.notifyUrl); } catch { throw new Error('TKASSA_NOTIFY_URL_INVALID'); }
    const host = url.hostname;
    if (url.protocol !== 'https:' || (url.port && url.port !== '443') || url.username ||
      url.password || url.hash || host === 'localhost' || host.endsWith('.local') ||
      /^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(host) || host === '[::1]') {
      throw new Error('TKASSA_NOTIFY_URL_INVALID');
    }
  }
}

export function isTkassaPaymentUrl(value: unknown): value is string {
  if (typeof value !== 'string') return false;
  try {
    const u = new URL(value);
    return u.protocol === 'https:' && !u.username && !u.password && (!u.port || u.port === '443') &&
      (u.hostname === 'pay.tbank-online.com' ||
        ['tinkoff.ru', 'tbank.ru'].some((host) => u.hostname === host || u.hostname.endsWith(`.${host}`)));
  } catch { return false; }
}

export function paymentPayloadForStorage(value: Record<string, unknown>): Record<string, unknown> {
  const copy = { ...value };
  delete copy.Token;
  delete copy.Password;
  return copy;
}

// Accepts a PEM bundle, also written on one line with literal "\n" (handy in .env files).
export function splitPem(bundle: string): string[] {
  const text = bundle.replace(/\\n/g, '\n');
  return text.match(/-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----/g) ?? [];
}

// ------------------------------------------------------------------ Token

// Token = hex SHA-256 (UTF-8) of the values of every root-level parameter plus
// {"Password": <terminal password>}, sorted by key and concatenated without separators.
// Nested objects and arrays (Receipt, DATA / Data, Shops) and Token itself are left out,
// and so are nulls (the notification docs: null values do not take part).
// The same rule signs our requests and T-Bank's notifications.
export async function tkassaToken(params: Record<string, unknown>, password: string): Promise<string> {
  const pairs: [string, string][] = [['Password', password]];
  for (const [key, value] of Object.entries(params)) {
    if (key === 'Token' || value === null || value === undefined || typeof value === 'object') continue;
    pairs.push([key, String(value)]);
  }
  // plain code-unit order, like Java's TreeMap in the docs (not localeCompare)
  pairs.sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
  const bytes = new TextEncoder().encode(pairs.map(([, value]) => value).join(''));
  const hash = new Uint8Array(await crypto.subtle.digest('SHA-256', bytes));
  return Array.from(hash, (b) => b.toString(16).padStart(2, '0')).join('');
}

export async function verifyTkassaToken(params: Record<string, unknown>, password: string): Promise<boolean> {
  const got = typeof params.Token === 'string' ? params.Token.toLowerCase() : '';
  const want = await tkassaToken(params, password);
  if (got.length !== want.length) return false;
  let diff = 0;
  for (let i = 0; i < want.length; i++) diff |= got.charCodeAt(i) ^ want.charCodeAt(i);
  return diff === 0;
}

// JSON.parse that keeps numbers exactly as T-Bank wrote them ("PaymentId": 8742591234 ->
// "8742591234"), so the token and ids never depend on float formatting. Runtimes without
// JSON.parse source text access accept only safe integers and reject lossy values.
export function parseLossless(text: string): Record<string, unknown> {
  const reviver = (_key: string, value: unknown, context?: { source?: string }) => {
    if (typeof value !== 'number') return value;
    if (context?.source) return context.source;
    if (!Number.isSafeInteger(value)) throw new Error('UNSAFE_PAYMENT_NUMBER');
    return String(value);
  };
  const body = JSON.parse(text, reviver as (key: string, value: unknown) => unknown);
  if (!body || typeof body !== 'object' || Array.isArray(body)) throw new Error('BAD_REQUEST');
  return body as Record<string, unknown>;
}

// ------------------------------------------------------------------ API calls

let httpClient: Deno.HttpClient | undefined;

// T-Bank's API certificates chain to the Russian Trusted Root CA (Mintsifry), which is not
// in Deno's default root store: without TKASSA_CA_CERTS every call fails with
// "invalid peer certificate: UnknownIssuer".
function clientFor(cfg: TkassaConfig): Deno.HttpClient | undefined {
  if (cfg.caCerts.length === 0) return undefined;
  httpClient ??= Deno.createHttpClient({ caCerts: cfg.caCerts });
  return httpClient;
}

export type TkassaResponse = {
  Success?: boolean;
  ErrorCode?: string | number;
  Message?: string;
  Details?: string;
  TerminalKey?: string;
  Status?: string;
  PaymentId?: string | number;
  OrderId?: string;
  Amount?: number | string;
  PaymentURL?: string;
  [key: string]: unknown;
};

export async function tkassaRequest(
  cfg: TkassaConfig,
  method: 'Init' | 'GetState' | 'CheckOrder' | 'Cancel',
  params: Record<string, unknown>,
  fetcher: typeof fetch = fetch,
): Promise<TkassaResponse> {
  if (![TKASSA_PRODUCTION_URL, TKASSA_TEST_URL].includes(cfg.apiUrl)) {
    throw new Error('TKASSA_API_URL_INVALID');
  }
  const body: Record<string, unknown> = { TerminalKey: cfg.terminalKey, ...params };
  body.Token = await tkassaToken(body, cfg.password);
  const client = clientFor(cfg);
  const res = await fetcher(`${cfg.apiUrl}/v2/${method}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(20_000),
    redirect: 'error',
    ...(client ? { client } : {}),
  });
  // lossless like the notifications: a PaymentId above 2^53 must be stored exactly as the later
  // CONFIRMED notification will send it, or confirm_payment_order() sees PAYMENT_MISMATCH
  const data = await res.text().then(parseLossless).catch(() => null);
  if (!res.ok || !data) throw new Error(`TKASSA_HTTP_${res.status}`);
  return data as TkassaResponse;
}

export function tkassaOk(res: TkassaResponse): boolean {
  return res.Success === true && String(res.ErrorCode ?? '') === '0';
}

// ------------------------------------------------------------------ receipt (54-FZ)

// One line per order. Price/Amount are in kopecks and must add up to the Init Amount.
// MeasurementUnit is required when the online cash register in the T-Business dashboard uses FFD 1.2.
export function buildReceipt(
  cfg: TkassaConfig,
  item: { name: string; amountKopecks: number },
  contact: { phone?: string | null; email?: string | null },
): Record<string, unknown> {
  const line: Record<string, unknown> = {
    Name: item.name.slice(0, 128),
    Price: item.amountKopecks,
    Quantity: 1,
    Amount: item.amountKopecks,
    Tax: cfg.tax,
    PaymentMethod: 'full_payment',
    PaymentObject: cfg.paymentObject,
  };
  if (cfg.ffdVersion === '1.2') line.MeasurementUnit = 'шт';
  const receipt: Record<string, unknown> = { Taxation: cfg.taxation, Items: [line] };
  if (contact.phone) receipt.Phone = contact.phone;
  if (contact.email) receipt.Email = contact.email;
  return receipt;
}

// ------------------------------------------------------------------ order status

export type OrderStatus = 'paid' | 'pending' | 'failed' | 'canceled' | 'refunded';

// T-Bank payment status -> payment_orders.status. Only CONFIRMED means the money is taken
// (terminal must be one-stage, PayType=O; AUTHORIZED alone is just a hold).
export function orderStatusFor(providerStatus: string): OrderStatus {
  switch (providerStatus) {
    case 'CONFIRMED':
      return 'paid';
    case 'REJECTED':
    case 'AUTH_FAIL':
    case 'DEADLINE_EXPIRED':
    case 'ATTEMPTS_EXPIRED':
      return 'failed';
    case 'CANCELED':
    case 'REVERSED':
      return 'canceled';
    case 'REFUNDED':
    case 'PARTIAL_REFUNDED':
    case 'PARTIAL_REVERSED':
      return 'refunded';
    default:
      return 'pending';
  }
}

export const isUuid = (value: string) =>
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);

// Applies a status that came from T-Bank (a verified notification or a GetState answer).
// Coins / VIP are granted only inside confirm_payment_order(), at most once per order.
export async function applyPaymentStatus(
  admin: SupabaseClient,
  p: {
    orderId: string;
    paymentId: string;
    status: string;
    success?: unknown;
    amount: unknown;
    environment: string;
    raw: unknown;
  },
): Promise<Record<string, unknown>> {
  const target = orderStatusFor(p.status);
  if (target === 'paid') {
    if (p.success !== true) throw new Error('INVALID_PAYMENT_SUCCESS');
    const amount = Number(p.amount);
    const { data, error } = await admin.rpc('confirm_payment_order', {
      p_order_id: p.orderId,
      p_payment_id: p.paymentId,
      p_amount_kopecks: Number.isSafeInteger(amount) ? amount : null,
      p_environment: p.environment,
      p_raw: p.raw ?? null,
    });
    if (error) throw new Error(error.message);
    return data;
  }
  const { data, error } = await admin.rpc('record_payment_event', {
    p_order_id: p.orderId,
    p_status: target,
    p_provider_status: p.status,
    p_payment_id: p.paymentId || null,
    p_payment_url: null,
    p_raw: p.raw ?? null,
  });
  if (error) throw new Error(error.message);
  return data;
}
