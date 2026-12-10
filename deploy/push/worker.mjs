import webpush from 'web-push';
import crypto from 'node:crypto';
import http2 from 'node:http2';
import { readFileSync, statSync, writeFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
import { setTimeout as sleep } from 'node:timers/promises';

const HEARTBEAT = '/tmp/web-push-heartbeat';
const UUID_RE = /^[a-f0-9-]{36}$/i;
const APNS_TOKEN_RE = /^[0-9a-f]{64,512}$/i;
const FCM_TOKEN_RE = /^[A-Za-z0-9:_-]{20,4096}$/;
const APNS_DEAD_REASONS = new Set(['BadDeviceToken', 'Unregistered', 'DeviceTokenNotForTopic']);

const cleanText = (value, max) => String(value ?? '').replace(/[\r\n\t]+/g, ' ').trim().slice(0, max);

export function allowedEndpoint(value) {
  try {
    const url = new URL(value);
    return url.protocol === 'https:' && !url.username && !url.password && (!url.port || url.port === '443')
      && (['fcm.googleapis.com', 'updates.push.services.mozilla.com', 'web.push.apple.com'].includes(url.hostname)
        || /^[a-z0-9-]+\.notify\.windows\.com$/.test(url.hostname));
  } catch { return false; }
}

// Shared copy formatter for Web Push and Mobile Push.
// 18+ drama titles and custom campaign text are always replaced with neutral lock-screen copy.
function formatMessage(job) {
  const ctx = job.context ?? {};
  const isAdult = ctx.is_adult === true;
  if (job.kind === 'test') {
    return {
      title: 'Уведомления работают 🔔',
      body: 'Здесь будут появляться напоминания и новинки DramaRU.',
      dramaId: null,
      episode: null,
      clientKind: 'preview',
      channelId: 'watch_reminders',
    };
  }
  if (job.kind === 'reward') {
    return {
      title: 'Ваш ежедневный подарок 🎁',
      body: 'Загляните в DramaRU и заберите бонус, если ещё не получили его сегодня.',
      dramaId: null,
      episode: null,
      clientKind: 'reward',
      channelId: 'daily_rewards',
    };
  }
  if (job.kind === 'continue') {
    const dramaId = ctx.drama_id;
    const episode = Number(ctx.episode_number);
    const stage = Number(ctx.stage ?? 1);
    const slot = String(ctx.slot ?? '');
    if (!UUID_RE.test(dramaId ?? '') || !Number.isInteger(episode) || episode < 1) {
      throw new Error('BAD_REMINDER_TARGET');
    }
    const safeTitle = isAdult ? '' : cleanText(ctx.title, 70);
    if (!safeTitle) {
      return {
        title: slot === 'lunch' ? 'Обеденный перерыв за сериалом ▶' : 'Продолжим историю? ▶',
        body: 'Вернитесь к сериалу — мы сохранили место, где вы остановились.',
        dramaId,
        episode,
        clientKind: 'continueWatching',
        channelId: 'watch_reminders',
      };
    }
    let title = `Продолжить: «${safeTitle}» ▶`;
    let body = `Мы сохранили место в ${episode}-й серии — возвращайтесь к просмотру.`;
    if (slot === 'lunch') {
      title = `Обеденный перерыв с «${safeTitle}» ▶`;
      body = `Мы сохранили место в ${episode}-й серии — самое время продолжить!`;
    } else if (slot === 'bedtime') {
      title = `Перед сном: «${safeTitle}» ▶`;
      body = `Вы остановились на ${episode}-й серии — узнайте, чем закончится история!`;
    } else if (stage === 0) {
      body = `Интрига на самом интересном месте! Ждём вас в ${episode}-й серии.`;
    } else if (stage >= 3) {
      body = `Вы остановились на ${episode}-й серии. Узнайте, что будет дальше!`;
    }
    return {
      title,
      body,
      dramaId,
      episode,
      clientKind: 'continueWatching',
      channelId: 'watch_reminders',
    };
  }
  if (job.kind === 'recommendation') {
    const dramaId = ctx.drama_id;
    if (!UUID_RE.test(dramaId ?? '')) throw new Error('BAD_REMINDER_TARGET');
    const safeTitle = isAdult ? '' : cleanText(ctx.title, 70);
    const slot = String(ctx.slot ?? '');
    const isNew = ctx.is_new === true;
    if (!safeTitle) {
      const neutralBySlot = {
        morning: {
          title: 'Утренняя премьера в DramaRU 🔥',
          body: 'Откройте DramaRU — для вас вышел новый короткий сериал.',
        },
        lunch: {
          title: 'Сериал на перерыв ✨',
          body: 'Отвлекитесь на пару минут — подобрали яркую историю в DramaRU.',
        },
        dinner: {
          title: 'Вечерний хит в DramaRU 🔥',
          body: 'Посмотрите, что сегодня выбирают зрители DramaRU.',
        },
        bedtime: {
          title: 'История перед сном 🌙',
          body: 'Откройте DramaRU — подобрали для вас захватывающий сериал на вечер.',
        },
      };
      const picked = neutralBySlot[slot] ?? {
        title: 'Подборка для вас ✨',
        body: 'Откройте DramaRU — подобрали для вас новый сериал.',
      };
      return {
        title: picked.title,
        body: picked.body,
        dramaId,
        episode: 1,
        clientKind: 'recommendation',
        channelId: 'recommendations',
      };
    }
    let title = `Советуем: «${safeTitle}» ✨`;
    let body = 'Захватывающая история уже ждёт вас в DramaRU — начните с 1-й серии.';
    if (slot === 'morning') {
      title = isNew ? `Премьера: «${safeTitle}» 🔥` : `Утренний выбор: «${safeTitle}» ☀️`;
      body = isNew
        ? 'Свежая новинка в DramaRU — посмотрите 1-ю серию за пару минут!'
        : 'Короткие серии по 1–2 минуты — начните день с яркой истории.';
    } else if (slot === 'lunch') {
      title = `На перерыв: «${safeTitle}» ✨`;
      body = 'Идеально для обеда — включите 1-ю серию и отвлекитесь от дел!';
    } else if (slot === 'dinner') {
      title = `Хит вечера: «${safeTitle}» 🔥`;
      body = 'Эту драму сейчас смотрят все — начните с 1-й серии за ужином!';
    } else if (slot === 'bedtime') {
      title = `Перед сном: «${safeTitle}» 🌙`;
      body = 'Осторожно, затягивает с первой минуты! Посмотрите 1-ю серию перед сном.';
    }
    return {
      title,
      body,
      dramaId,
      episode: 1,
      clientKind: 'recommendation',
      channelId: 'recommendations',
    };
  }
  if (job.kind === 'campaign') {
    const dramaId = ctx.drama_id ?? null;
    if (dramaId !== null && !UUID_RE.test(dramaId)) throw new Error('BAD_REMINDER_TARGET');
    const title = isAdult ? 'Новая премьера в DramaRU ✨' : (cleanText(ctx.title, 120) || 'Новинка в DramaRU ✨');
    const body = isAdult
      ? 'Откройте DramaRU, чтобы посмотреть новое поступление.'
      : (cleanText(ctx.body, 240) || 'Загляните в DramaRU — для вас есть новый сериал.');
    return {
      title,
      body,
      dramaId,
      episode: dramaId ? 1 : null,
      clientKind: 'campaign',
      channelId: 'recommendations',
    };
  }
  throw new Error('BAD_REMINDER_KIND');
}

export function notificationPayload(job) {
  const msg = formatMessage(job);
  let path = '/account/#browser-notifications';
  if (job.kind === 'reward') path = '/account/#checkin-card';
  else if (job.kind === 'continue') path = `/watch/?id=${msg.dramaId}&ep=${msg.episode}&resume=1`;
  else if (job.kind === 'recommendation') path = `/watch/?id=${msg.dramaId}&ep=1`;
  else if (job.kind === 'campaign') path = msg.dramaId ? `/watch/?id=${msg.dramaId}&ep=1` : '/';
  return { kind: job.kind, userId: job.user_id, title: msg.title, body: msg.body, path };
}

export function mobileNotificationPayload(job) {
  const msg = formatMessage(job);
  const data = {
    v: '1',
    kind: msg.clientKind,
    user: String(job.user_id ?? ''),
  };
  if (msg.dramaId) data.drama = msg.dramaId;
  if (msg.episode) data.episode = String(msg.episode);
  if (job.campaign_id) data.campaign = String(job.campaign_id);
  return { title: msg.title, body: msg.body, channelId: msg.channelId, data };
}

// ---------------------------------------------------------------- key loaders & JWT auth

const normalizePem = (raw) => String(raw ?? '').replace(/\\n/g, '\n').trim();

export function loadApnsConfig(env = process.env) {
  const keyId = env.APNS_KEY_ID?.trim();
  const teamId = env.APNS_TEAM_ID?.trim();
  const bundleId = (env.APNS_BUNDLE_ID || 'com.dramaru.app').trim();
  let privateKey = normalizePem(env.APNS_PRIVATE_KEY);
  if (!privateKey && env.APNS_PRIVATE_KEY_FILE?.trim()) {
    privateKey = readFileSync(env.APNS_PRIVATE_KEY_FILE.trim(), 'utf8').trim();
  }
  if (!keyId || !teamId || !bundleId || !privateKey) return null;
  return { keyId, teamId, bundleId, privateKey };
}

export function loadFcmConfig(env = process.env) {
  if (env.FCM_SERVICE_ACCOUNT_FILE?.trim()) {
    const json = JSON.parse(readFileSync(env.FCM_SERVICE_ACCOUNT_FILE.trim(), 'utf8'));
    if (json.project_id && json.client_email && json.private_key) {
      return {
        projectId: String(json.project_id).trim(),
        clientEmail: String(json.client_email).trim(),
        privateKey: normalizePem(json.private_key),
      };
    }
  }
  const projectId = env.FCM_PROJECT_ID?.trim();
  const clientEmail = env.FCM_CLIENT_EMAIL?.trim();
  const privateKey = normalizePem(env.FCM_PRIVATE_KEY);
  if (!projectId || !clientEmail || !privateKey) return null;
  return { projectId, clientEmail, privateKey };
}

let cachedApnsJwt = { token: '', exp: 0 };
export function signApnsJwt(config, nowSec = Math.floor(Date.now() / 1000)) {
  if (cachedApnsJwt.token && cachedApnsJwt.exp > nowSec + 60) return cachedApnsJwt.token;
  const header = Buffer.from(JSON.stringify({ alg: 'ES256', kid: config.keyId })).toString('base64url');
  const claims = Buffer.from(JSON.stringify({ iss: config.teamId, iat: nowSec })).toString('base64url');
  const input = `${header}.${claims}`;
  // JWS ES256 requires raw IEEE P1363 (r || s) 64-byte signature, not ASN.1 DER.
  const sig = crypto.sign('sha256', Buffer.from(input), {
    key: config.privateKey,
    dsaEncoding: 'ieee-p1363',
  }).toString('base64url');
  const token = `${input}.${sig}`;
  cachedApnsJwt = { token, exp: nowSec + 50 * 60 };
  return token;
}

let cachedFcmToken = { token: '', exp: 0 };
export async function getFcmAccessToken(config, { fetchImpl = fetch, nowSec = Math.floor(Date.now() / 1000) } = {}) {
  if (cachedFcmToken.token && cachedFcmToken.exp > nowSec + 300) return cachedFcmToken.token;
  const header = Buffer.from(JSON.stringify({ alg: 'RS256', typ: 'JWT' })).toString('base64url');
  const claims = Buffer.from(JSON.stringify({
    iss: config.clientEmail,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: nowSec,
    exp: nowSec + 3600,
  })).toString('base64url');
  const assertion = `${header}.${claims}.${crypto.sign('RSA-SHA256', Buffer.from(`${header}.${claims}`), config.privateKey).toString('base64url')}`;
  const response = await fetchImpl('https://oauth2.googleapis.com/token', {
    method: 'POST',
    signal: AbortSignal.timeout(15000),
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
  });
  if (!response.ok) {
    const err = new Error('FCM_OAUTH_FAILED');
    err.statusCode = response.status;
    throw err;
  }
  const data = await response.json();
  cachedFcmToken = { token: data.access_token, exp: nowSec + Number(data.expires_in ?? 3600) };
  return cachedFcmToken.token;
}

// ---------------------------------------------------------------- APNs & FCM senders

export async function sendApns(job, payload, config) {
  const token = String(job.token ?? '').trim().toLowerCase();
  if (!APNS_TOKEN_RE.test(token)) {
    return { ok: false, status: 400, reason: 'BadDeviceToken', removeToken: true };
  }
  const authority = job.apns_environment === 'sandbox'
    ? 'https://api.sandbox.push.apple.com'
    : 'https://api.push.apple.com';
  const jwt = signApnsJwt(config);
  const expiration = Math.max(0, Math.floor(new Date(job.expires_at).getTime() / 1000));
  const body = JSON.stringify({
    aps: {
      alert: { title: payload.title, body: payload.body },
      sound: 'default',
    },
    ...payload.data,
  });

  return await new Promise((resolve) => {
    let settled = false;
    const done = (result) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      try { client.close(); } catch { /* ignore */ }
      resolve(result);
    };
    const client = http2.connect(authority);
    const timer = setTimeout(() => {
      try { client.destroy(); } catch { /* ignore */ }
      done({ ok: false, status: 0, reason: 'TIMEOUT', removeToken: false });
    }, 15000);
    client.on('error', () => done({ ok: false, status: 0, reason: 'NETWORK_ERROR', removeToken: false }));

    const req = client.request({
      ':method': 'POST',
      ':path': `/3/device/${token}`,
      authorization: `bearer ${jwt}`,
      'apns-topic': config.bundleId,
      'apns-push-type': 'alert',
      'apns-priority': '10',
      'apns-expiration': String(expiration),
      'content-type': 'application/json',
      'content-length': Buffer.byteLength(body),
    });

    let status = 0;
    const chunks = [];
    req.on('response', (headers) => { status = Number(headers[':status'] ?? 0); });
    req.on('data', (chunk) => chunks.push(chunk));
    req.on('error', () => done({ ok: false, status: 0, reason: 'STREAM_ERROR', removeToken: false }));
    req.on('end', () => {
      if (status === 200) return done({ ok: true, status: 200, reason: null, removeToken: false });
      let reason = '';
      try { reason = JSON.parse(Buffer.concat(chunks).toString('utf8')).reason ?? ''; } catch { /* ignore */ }
      if (status === 403 && reason === 'ExpiredProviderToken') {
        cachedApnsJwt = { token: '', exp: 0 };
      }
      const removeToken = status === 410 || (status === 400 && APNS_DEAD_REASONS.has(reason));
      done({ ok: false, status, reason, removeToken });
    });
    req.end(body);
  });
}

export async function sendFcm(job, payload, config, { fetchImpl = fetch } = {}) {
  const token = String(job.token ?? '').trim();
  if (!FCM_TOKEN_RE.test(token)) {
    return { ok: false, status: 400, reason: 'INVALID_TOKEN', removeToken: true };
  }
  const ttl = Math.max(60, Math.min(86400, Math.floor((new Date(job.expires_at) - Date.now()) / 1000)));
  let accessToken;
  try {
    accessToken = await getFcmAccessToken(config, { fetchImpl });
  } catch (error) {
    return { ok: false, status: Number.isInteger(error.statusCode) ? error.statusCode : 0, reason: 'OAUTH_ERROR', removeToken: false };
  }
  let response;
  try {
    response = await fetchImpl(`https://fcm.googleapis.com/v1/projects/${encodeURIComponent(config.projectId)}/messages:send`, {
      method: 'POST',
      signal: AbortSignal.timeout(15000),
      headers: {
        Authorization: `Bearer ${accessToken}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify({
        message: {
          token,
          notification: { title: payload.title, body: payload.body },
          android: {
            priority: 'HIGH',
            ttl: `${ttl}s`,
            notification: {
              channel_id: payload.channelId,
              icon: 'ic_notification',
              sound: 'default',
              visibility: 'PRIVATE',
            },
          },
          data: payload.data,
        },
      }),
    });
  } catch {
    return { ok: false, status: 0, reason: 'NETWORK_ERROR', removeToken: false };
  }
  if (response.ok) return { ok: true, status: response.status, reason: null, removeToken: false };
  if (response.status === 401) cachedFcmToken = { token: '', exp: 0 };
  let errorCode = '';
  let errorMessage = '';
  try {
    const json = await response.json();
    const err = json?.error ?? {};
    errorMessage = String(err.message ?? '');
    const detail = Array.isArray(err.details) ? err.details.find((d) => d?.errorCode) : null;
    errorCode = String(detail?.errorCode ?? err.status ?? '');
  } catch { /* ignore */ }
  const removeToken = response.status === 404
    || errorCode === 'UNREGISTERED'
    || errorCode === 'SENDER_ID_MISMATCH'
    || (response.status === 400 && /registration token/i.test(errorMessage));
  return { ok: false, status: response.status, reason: errorCode || 'FCM_ERROR', removeToken };
}

// ---------------------------------------------------------------- Supabase RPC & job processors

async function rpc(name, body = {}) {
  const response = await fetch(process.env.SUPABASE_URL + '/rest/v1/rpc/' + name, {
    method: 'POST',
    signal: AbortSignal.timeout(20000),
    headers: {
      'Content-Type': 'application/json',
      apikey: process.env.SUPABASE_SERVICE_ROLE_KEY,
      Authorization: 'Bearer ' + process.env.SUPABASE_SERVICE_ROLE_KEY,
    },
    body: JSON.stringify(body),
  });
  if (!response.ok) throw new Error('RPC_' + response.status);
  const text = await response.text();
  return text ? JSON.parse(text) : null;
}

export async function processJob(job, { call = rpc, send = (...args) => webpush.sendNotification(...args) } = {}) {
  const finish = (success, code) => call('finish_web_push_job', {
    p_id: job.id, p_claim_token: job.claim_token, p_success: success, p_http_status: code,
  });
  if (!allowedEndpoint(job.endpoint)) { await finish(false, 400); return; }
  let payload;
  try { payload = notificationPayload(job); } catch { await finish(false, 400); return; }
  const ttl = Math.floor((new Date(job.expires_at) - Date.now()) / 1000);
  if (!Number.isFinite(ttl) || ttl <= 0) { await finish(false, 400); return; }
  try {
    await send({ endpoint: job.endpoint, keys: { p256dh: job.p256dh, auth: job.auth } }, JSON.stringify(payload), {
      vapidDetails: {
        subject: process.env.WEB_PUSH_SUBJECT,
        publicKey: process.env.WEB_PUSH_PUBLIC_KEY,
        privateKey: process.env.WEB_PUSH_PRIVATE_KEY,
      },
      contentEncoding: 'aes128gcm',
      urgency: 'normal',
      timeout: 15000,
      TTL: Math.min(86400, ttl),
    });
  } catch (error) {
    const code = Number.isInteger(error.statusCode) ? error.statusCode : 0;
    await finish(false, code);
    console.warn(JSON.stringify({ event: 'push_failed', id: job.id, status: code }));
    return;
  }
  // A failed DB acknowledgement is retried via the lease, not by an immediate second send.
  await finish(true, 201);
  console.log(JSON.stringify({ event: 'push_accepted', id: job.id }));
}

export async function processMobileJob(job, {
  call = rpc,
  apnsConfig = null,
  fcmConfig = null,
  apnsSender = sendApns,
  fcmSender = sendFcm,
} = {}) {
  const finish = (success, code, reason = null, removeToken = false) => call('finish_mobile_push_job', {
    p_id: job.id,
    p_claim_token: job.claim_token,
    p_success: success,
    p_http_status: code,
    p_reason: reason,
    p_remove_token: removeToken,
  });
  let payload;
  try { payload = mobileNotificationPayload(job); } catch {
    await finish(false, 400, 'BAD_PAYLOAD', false);
    return;
  }
  const ttl = Math.floor((new Date(job.expires_at) - Date.now()) / 1000);
  if (!Number.isFinite(ttl) || ttl <= 0) {
    await finish(false, 400, 'EXPIRED', false);
    return;
  }
  let result;
  if (job.platform === 'ios') {
    if (!apnsConfig) { await finish(false, 0, 'APNS_NOT_CONFIGURED', false); return; }
    result = await apnsSender(job, payload, apnsConfig);
  } else if (job.platform === 'android') {
    if (!fcmConfig) { await finish(false, 0, 'FCM_NOT_CONFIGURED', false); return; }
    result = await fcmSender(job, payload, fcmConfig);
  } else {
    await finish(false, 400, 'BAD_PLATFORM', false);
    return;
  }
  await finish(Boolean(result.ok), Number(result.status ?? 0), result.reason ?? null, Boolean(result.removeToken));
  console.log(JSON.stringify({
    event: result.ok ? 'mobile_push_accepted' : 'mobile_push_failed',
    platform: job.platform,
    kind: job.kind,
    id: job.id,
    status: result.status,
    ...(result.ok ? {} : { reason: result.reason, removed: Boolean(result.removeToken) }),
  }));
}

async function main() {
  if (process.argv.includes('--healthcheck')) {
    try { return Date.now() - statSync(HEARTBEAT).mtimeMs < 180000 ? 0 : 1; } catch { return 1; }
  }
  let stopping = false;
  process.on('SIGTERM', () => { stopping = true; });
  process.on('SIGINT', () => { stopping = true; });

  while (!stopping) {
    try {
      if (process.env.WEB_PUSH_ENABLED === 'true') {
        if (!process.env.WEB_PUSH_PUBLIC_KEY || !process.env.WEB_PUSH_PRIVATE_KEY || !process.env.WEB_PUSH_SUBJECT) {
          throw new Error('VAPID_NOT_CONFIGURED');
        }
        await rpc('enqueue_web_push_reminders');
        for (let i = 0; i < 10 && !stopping; i++) {
          const jobs = await rpc('claim_web_push_jobs', { p_limit: 5 });
          if (!jobs?.length) break;
          for (const job of jobs) {
            if (stopping) break;
            await processJob(job);
          }
          writeFileSync(HEARTBEAT, 'ok');
        }
      }

      if (process.env.MOBILE_PUSH_ENABLED === 'true') {
        const apnsConfig = loadApnsConfig();
        const fcmConfig = loadFcmConfig();
        const platforms = [
          ...(apnsConfig ? ['ios'] : []),
          ...(fcmConfig ? ['android'] : []),
        ];
        if (platforms.length > 0) {
          await rpc('enqueue_mobile_push_reminders');
          for (let i = 0; i < 20 && !stopping; i++) {
            const jobs = await rpc('claim_mobile_push_jobs', { p_limit: 10, p_platforms: platforms });
            if (!jobs?.length) break;
            for (const job of jobs) {
              if (stopping) break;
              await processMobileJob(job, { apnsConfig, fcmConfig });
            }
            writeFileSync(HEARTBEAT, 'ok');
          }
        }
      }

      writeFileSync(HEARTBEAT, 'ok');
    } catch (error) {
      console.error(JSON.stringify({
        event: 'push_cycle_failed',
        code: /^(RPC_\d+|VAPID_NOT_CONFIGURED)$/.test(error.message) ? error.message : error.name,
      }));
    }
    for (let i = 0; i < 30 && !stopping; i++) await sleep(1000);
  }
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = await main();
}
