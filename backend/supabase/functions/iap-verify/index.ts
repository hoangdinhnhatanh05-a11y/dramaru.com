// Xác minh giao dịch mua trong app (Apple / Google) rồi cộng xu hoặc gia hạn VIP.
//
// App gửi lên:
//   { platform: 'ios', transactionId }                 sau khi mua / khôi phục trên iPhone
//   { platform: 'android', productId, purchaseToken }  sau khi mua / khôi phục trên Android
//   { action: 'sync' }                                 hỏi lại cửa hàng hạn VIP tự gia hạn
//
// Không bao giờ tin dữ liệu app gửi: mọi giao dịch được hỏi lại trực tiếp Apple/Google,
// và grant_purchase() trong database chỉ cộng mỗi giao dịch một lần.
//
// Biến môi trường (Supabase Dashboard > Edge Functions > Secrets):
//   APPLE_BUNDLE_ID, APPLE_IAP_ISSUER_ID, APPLE_IAP_KEY_ID, APPLE_IAP_PRIVATE_KEY (.p8)
//   ANDROID_PACKAGE_NAME, GOOGLE_SERVICE_ACCOUNT_JSON
//   IAP_ALLOW_UNVERIFIED=true  -> CHỈ dùng khi chạy thử trên máy, bỏ qua bước hỏi cửa hàng

import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
import { withEdgeTelemetry } from '../_shared/telemetry.ts';
import { decodeJwt, importPKCS8, SignJWT } from 'npm:jose@5.9.6';

type Verified = {
  productId: string;
  transactionId: string;
  originalTransactionId?: string | null;
  expiresAt?: string | null;
  environment?: string;
  // appAccountToken / obfuscatedAccountId: user id the purchase was made for
  accountToken?: string | null;
  raw: unknown;
};

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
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
    headers: { 'Content-Type': 'application/json' },
  });

// ------------------------------------------------------------------ Apple

async function appleToken(): Promise<string> {
  const key = await importPKCS8(Deno.env.get('APPLE_IAP_PRIVATE_KEY')!, 'ES256');
  return await new SignJWT({ bid: Deno.env.get('APPLE_BUNDLE_ID') })
    .setProtectedHeader({ alg: 'ES256', kid: Deno.env.get('APPLE_IAP_KEY_ID')!, typ: 'JWT' })
    .setIssuer(Deno.env.get('APPLE_IAP_ISSUER_ID')!)
    .setIssuedAt()
    .setExpirationTime('5m')
    .setAudience('appstoreconnect-v1')
    .sign(key);
}

// Production first, sandbox for TestFlight and App Review purchases.
async function appleGet(path: string): Promise<any> {
  const token = await appleToken();
  for (const host of [
    'https://api.storekit.itunes.apple.com',
    'https://api.storekit-sandbox.itunes.apple.com',
  ]) {
    const res = await fetch(`${host}${path}`, { headers: { Authorization: `Bearer ${token}` } });
    if (res.status === 404) continue;
    if (!res.ok) throw new HttpError(502, `APPLE_${res.status}`);
    return await res.json();
  }
  throw new HttpError(404, 'TRANSACTION_NOT_FOUND');
}

// The signed payloads come straight from Apple over TLS, so decoding is enough.
function appleTransaction(signed: string): Verified {
  const tx = decodeJwt(signed) as Record<string, any>;
  if (tx.bundleId !== Deno.env.get('APPLE_BUNDLE_ID')) throw new HttpError(400, 'WRONG_APP');
  if (tx.revocationDate) throw new HttpError(400, 'REVOKED');
  return {
    productId: tx.productId,
    transactionId: String(tx.transactionId),
    originalTransactionId: String(tx.originalTransactionId),
    expiresAt: tx.expiresDate ? new Date(tx.expiresDate).toISOString() : null,
    environment: tx.environment,
    accountToken: tx.appAccountToken ?? null,
    raw: tx,
  };
}

async function verifyApple(transactionId: string): Promise<Verified> {
  const { signedTransactionInfo } = await appleGet(
    `/inApps/v1/transactions/${encodeURIComponent(transactionId)}`,
  );
  const tx = appleTransaction(signedTransactionInfo);
  if (!tx.expiresAt) return tx;
  // subscription: the app may hand over an old renewal, take the newest one
  const status = await appleGet(
    `/inApps/v1/subscriptions/${encodeURIComponent(tx.originalTransactionId!)}`,
  );
  let latest = tx;
  for (const group of status.data ?? []) {
    for (const last of group.lastTransactions ?? []) {
      const candidate = appleTransaction(last.signedTransactionInfo);
      if ((candidate.expiresAt ?? '') > (latest.expiresAt ?? '')) latest = candidate;
    }
  }
  return latest;
}

// ------------------------------------------------------------------ Google

async function googleAccessToken(): Promise<string> {
  const sa = JSON.parse(Deno.env.get('GOOGLE_SERVICE_ACCOUNT_JSON')!);
  const key = await importPKCS8(sa.private_key, 'RS256');
  const assertion = await new SignJWT({ scope: 'https://www.googleapis.com/auth/androidpublisher' })
    .setProtectedHeader({ alg: 'RS256', typ: 'JWT' })
    .setIssuer(sa.client_email)
    .setAudience('https://oauth2.googleapis.com/token')
    .setIssuedAt()
    .setExpirationTime('1h')
    .sign(key);
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });
  if (!res.ok) throw new HttpError(502, 'GOOGLE_AUTH');
  return (await res.json()).access_token;
}

async function verifyGoogle(productId: string, token: string, subscription: boolean): Promise<Verified> {
  const base = `https://androidpublisher.googleapis.com/androidpublisher/v3/applications/${
    Deno.env.get('ANDROID_PACKAGE_NAME')
  }/purchases`;
  const headers = { Authorization: `Bearer ${await googleAccessToken()}` };
  if (!subscription) {
    const res = await fetch(`${base}/products/${productId}/tokens/${token}`, { headers });
    if (!res.ok) throw new HttpError(res.status === 404 ? 404 : 502, `GOOGLE_${res.status}`);
    const p = await res.json();
    if (p.purchaseState !== 0) throw new HttpError(400, 'NOT_PURCHASED');
    return {
      productId,
      transactionId: p.orderId ?? token,
      environment: p.purchaseType === 0 ? 'Sandbox' : 'Production',
      accountToken: p.obfuscatedExternalAccountId ?? null,
      raw: p,
    };
  }
  const res = await fetch(`${base}/subscriptionsv2/tokens/${token}`, { headers });
  if (!res.ok) throw new HttpError(res.status === 404 ? 404 : 502, `GOOGLE_${res.status}`);
  const s = await res.json();
  const item = (s.lineItems ?? [])[0];
  if (!item) throw new HttpError(400, 'NOT_PURCHASED');
  return {
    productId: item.productId,
    transactionId: s.latestOrderId ?? token,
    originalTransactionId: token,
    expiresAt: item.expiryTime,
    environment: s.testPurchase ? 'Sandbox' : 'Production',
    accountToken: s.externalAccountIdentifiers?.obfuscatedExternalAccountId ?? null,
    raw: s,
  };
}

// ------------------------------------------------------------------ handler

async function productKind(productId: string) {
  const { data } = await admin.from('store_products')
    .select('id, kind, is_subscription').eq('id', productId).maybeSingle();
  if (!data) throw new HttpError(400, 'PRODUCT_NOT_FOUND');
  return data as { id: string; kind: string; is_subscription: boolean };
}

async function grant(userId: string, platform: string, v: Verified) {
  const product = await productKind(v.productId);
  // a coin pack must be claimed by the account that bought it; a subscription
  // may be restored onto a new account of the same Apple ID / Google account
  if (product.kind === 'coins' && v.accountToken && v.accountToken !== userId) {
    throw new HttpError(403, 'OTHER_ACCOUNT');
  }
  const { data, error } = await admin.rpc('grant_purchase', {
    p_user: userId,
    p_platform: platform,
    p_product_id: v.productId,
    p_transaction_id: v.transactionId,
    p_original_transaction_id: v.originalTransactionId ?? null,
    p_expires_at: v.expiresAt ?? null,
    p_environment: v.environment ?? null,
    p_raw: v.raw ?? null,
  });
  if (error) throw new HttpError(400, error.message);
  return data;
}

Deno.serve(withEdgeTelemetry('iap-verify', admin, async (req) => {
  try {
    const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
    const { data: { user } } = await admin.auth.getUser(jwt);
    if (!user) throw new HttpError(401, 'NOT_AUTHENTICATED');

    const body = await req.json().catch(() => ({}));
    const devMode = Deno.env.get('IAP_ALLOW_UNVERIFIED') === 'true';

    if (body.action === 'sync') {
      const { data: sub } = await admin.from('purchases')
        .select('platform, product_id, original_transaction_id, transaction_id')
        .eq('user_id', user.id).not('expires_at', 'is', null)
        .order('expires_at', { ascending: false }).limit(1).maybeSingle();
      if (!sub || devMode) return json({ synced: false });
      const v = sub.platform === 'ios'
        ? await verifyApple(sub.transaction_id)
        : await verifyGoogle(sub.product_id, sub.original_transaction_id, true);
      return json(await grant(user.id, sub.platform, v));
    }

    if (devMode) {
      // local testing with Xcode StoreKit files: trust the app, never in production
      const transactionId = body.transactionId ?? body.purchaseToken;
      if (!body.productId || !transactionId) throw new HttpError(400, 'BAD_REQUEST');
      // no store expiry here: grant_purchase extends VIP by the product's vip_days
      return json(await grant(user.id, 'dev', {
        productId: body.productId,
        transactionId: `${body.platform ?? 'dev'}:${transactionId}`,
        expiresAt: null,
        environment: 'Local',
        raw: body,
      }));
    }

    if (body.platform === 'ios' && body.transactionId) {
      return json(await grant(user.id, 'ios', await verifyApple(String(body.transactionId))));
    }
    if (body.platform === 'android' && body.productId && body.purchaseToken) {
      const product = await productKind(body.productId);
      const v = await verifyGoogle(body.productId, body.purchaseToken, product.is_subscription);
      return json(await grant(user.id, 'android', v));
    }
    throw new HttpError(400, 'BAD_REQUEST');
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    console.error('iap-verify', e);
    return json({ error: (e as Error).message }, status);
  }
}));
