import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import test from 'node:test';
import {
  allowedEndpoint,
  mobileNotificationPayload,
  notificationPayload,
  processJob,
  processMobileJob,
  sendFcm,
  signApnsJwt,
} from './worker.mjs';

const DRAMA_ID = '00000000-0000-0000-0000-000000000001';
const job = {
  id: 'job',
  claim_token: 'lease',
  kind: 'continue',
  user_id: 'owner',
  endpoint: 'https://fcm.googleapis.com/wp/example',
  p256dh: 'public',
  auth: 'auth',
  expires_at: new Date(Date.now() + 60000).toISOString(),
  context: { drama_id: DRAMA_ID, episode_number: 2, stage: 1, is_adult: false, title: 'Секрет миллиардера' },
};

test('push endpoints exclude local services, credentials and lookalike domains', () => {
  assert.equal(allowedEndpoint(job.endpoint), true);
  assert.equal(allowedEndpoint('https://web.push.apple.com/example'), true);
  for (const endpoint of [
    'http://127.0.0.1/',
    'https://fcm.googleapis.com.evil.test/x',
    'https://fcm.googleapis.com@127.0.0.1/',
    'https://fcm.googleapis.com:8443/x',
  ]) assert.equal(allowedEndpoint(endpoint), false);
});

test('non-adult continue payload includes title and episode; 18+ masks title on lock screen', () => {
  const normal = notificationPayload(job);
  assert.ok(normal.path.startsWith('/watch/'));
  assert.match(normal.path, /resume=1/);
  assert.match(normal.title, /Секрет миллиардера/);
  assert.match(normal.body, /2-й серии/);

  const adult = notificationPayload({
    ...job,
    context: { ...job.context, is_adult: true, title: 'Секретный 18+ сериал' },
  });
  assert.ok(!JSON.stringify(adult).includes('Секретный 18+ сериал'));
  assert.match(adult.title, /Продолжим историю/);
});

test('mobile payloads map kinds, channel IDs, recommendations and adult campaign masking', () => {
  const reco = mobileNotificationPayload({
    kind: 'recommendation',
    user_id: 'u1',
    context: { drama_id: DRAMA_ID, is_adult: false, title: 'Новая любовь' },
  });
  assert.equal(reco.channelId, 'recommendations');
  assert.equal(reco.data.kind, 'recommendation');
  assert.equal(reco.data.drama, DRAMA_ID);
  assert.match(reco.title, /Новая любовь/);

  const adultCamp = mobileNotificationPayload({
    kind: 'campaign',
    campaign_id: 'c1',
    user_id: 'u1',
    context: { drama_id: DRAMA_ID, is_adult: true, title: 'Взрослый хит', body: 'Подробности 18+' },
  });
  assert.ok(!JSON.stringify(adultCamp).includes('Взрослый хит'));
  assert.ok(!JSON.stringify(adultCamp).includes('Подробности 18+'));
  assert.equal(adultCamp.data.kind, 'campaign');
  assert.equal(adultCamp.data.campaign, 'c1');

  for (const [slot, expected] of [
    ['morning', /Премьера: «Тайный наследник»/],
    ['lunch', /На перерыв: «Тайный наследник»/],
    ['dinner', /Хит вечера: «Тайный наследник»/],
    ['bedtime', /Перед сном: «Тайный наследник»/],
  ]) {
    const slotMsg = mobileNotificationPayload({
      kind: 'recommendation',
      user_id: 'u1',
      context: { drama_id: DRAMA_ID, is_adult: false, title: 'Тайный наследник', slot, is_new: true },
    });
    assert.match(slotMsg.title, expected);
    assert.equal(slotMsg.data.kind, 'recommendation');

    const masked = mobileNotificationPayload({
      kind: 'recommendation',
      user_id: 'u1',
      context: { drama_id: DRAMA_ID, is_adult: true, title: 'Секрет 18+', slot, is_new: true },
    });
    assert.ok(!JSON.stringify(masked).includes('Секрет 18+'));
  }
});

test('APNs JWT produces a valid IEEE P1363 ES256 signature', () => {
  const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const pem = privateKey.export({ type: 'pkcs8', format: 'pem' }).toString();
  const token = signApnsJwt({ keyId: 'ABC1234567', teamId: 'TEAM123456', bundleId: 'com.dramaru.app', privateKey: pem }, 1700000000);
  const [header, claims, sig] = token.split('.');
  assert.equal(JSON.parse(Buffer.from(header, 'base64url').toString()).kid, 'ABC1234567');
  assert.equal(JSON.parse(Buffer.from(claims, 'base64url').toString()).iss, 'TEAM123456');
  const sigBuf = Buffer.from(sig, 'base64url');
  assert.equal(sigBuf.length, 64);
  assert.equal(crypto.verify('sha256', Buffer.from(`${header}.${claims}`), { key: publicKey, dsaEncoding: 'ieee-p1363' }, sigBuf), true);
});

test('FCM sender maps UNREGISTERED to token removal and passes string data', async () => {
  const { privateKey } = crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
  const cfg = {
    projectId: 'dramaru-test',
    clientEmail: 'push@dramaru-test.iam.gserviceaccount.com',
    privateKey: privateKey.export({ type: 'pkcs8', format: 'pem' }).toString(),
  };
  let sentBody = null;
  const fetchImpl = async (url, init) => {
    if (String(url).includes('oauth2.googleapis.com')) {
      return new Response(JSON.stringify({ access_token: 'tok', expires_in: 3600 }), { status: 200 });
    }
    sentBody = JSON.parse(init.body);
    return new Response(JSON.stringify({
      error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] },
    }), { status: 404 });
  };
  const mJob = {
    id: 'mj1',
    claim_token: 'l1',
    platform: 'android',
    token: 'fcm_token_' + 'A'.repeat(30),
    kind: 'continue',
    user_id: 'u1',
    expires_at: new Date(Date.now() + 60000).toISOString(),
    context: { drama_id: DRAMA_ID, episode_number: 3, is_adult: false, title: 'Тест' },
  };
  const payload = mobileNotificationPayload(mJob);
  const res = await sendFcm(mJob, payload, cfg, { fetchImpl });
  assert.equal(res.ok, false);
  assert.equal(res.removeToken, true);
  assert.equal(sentBody.message.data.episode, '3');
  assert.equal(sentBody.message.android.notification.channel_id, 'watch_reminders');
});

test('processMobileJob routes iOS and records dead token removal', async () => {
  let recorded;
  await processMobileJob({
    id: 'mj2',
    claim_token: 'l2',
    platform: 'ios',
    apns_environment: 'sandbox',
    token: 'ab'.repeat(32),
    kind: 'reward',
    user_id: 'u1',
    expires_at: new Date(Date.now() + 60000).toISOString(),
    context: {},
  }, {
    apnsConfig: { keyId: 'K', teamId: 'T', bundleId: 'com.dramaru.app', privateKey: 'P' },
    apnsSender: async () => ({ ok: false, status: 410, reason: 'Unregistered', removeToken: true }),
    call: async (_name, data) => { recorded = data; },
  });
  assert.equal(recorded.p_success, false);
  assert.equal(recorded.p_remove_token, true);
  assert.equal(recorded.p_http_status, 410);
});

test('expired web subscriptions are reported for removal; network failures are retryable', async () => {
  for (const code of [410, 0, 429]) {
    let recorded;
    await processJob(job, {
      send: async () => { throw Object.assign(new Error('private endpoint detail'), { statusCode: code }); },
      call: async (_name, data) => { recorded = data; },
    });
    assert.equal(recorded.p_success, false);
    assert.equal(recorded.p_http_status, code);
  }
});

test('a failed database acknowledgement never triggers an immediate duplicate delivery', async () => {
  let sent = 0;
  await assert.rejects(processJob(job, {
    send: async () => { sent++; },
    call: async () => { throw new Error('offline'); },
  }));
  assert.equal(sent, 1);
});
