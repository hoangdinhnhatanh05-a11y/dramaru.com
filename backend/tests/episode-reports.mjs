// Local integration checks; all users, dramas and reports created here are removed.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { fileURLToPath } from 'node:url';
import { createClient } from '@supabase/supabase-js';

const root = fileURLToPath(new URL('../', import.meta.url));
const output = execFileSync(root + 'node_modules/.bin/supabase', ['status', '-o', 'env'],
  { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
const env = name => output.match(new RegExp('^' + name + '="?([^"\\n]*)"?$', 'm'))?.[1];
const url = env('API_URL');
assert.equal(url, 'http://127.0.0.1:54321', 'Tests must only use the local backend');
const publicKey = env('PUBLISHABLE_KEY') || env('ANON_KEY');
const options = { auth: { persistSession: false, autoRefreshToken: false } };
const service = createClient(url, env('SERVICE_ROLE_KEY'), options);
const guest = createClient(url, publicKey, options);
const moderator = createClient(url, publicKey, options);
const unauthenticated = createClient(url, publicKey, options);
const dramaId = randomUUID();
const hiddenDramaId = randomUUID();
const episodeId = randomUUID();
const hiddenEpisodeId = randomUUID();
const users = [];

// RFC 6238 code of an authenticator app for a base32 TOTP secret
function totp(secret, at = Date.now()) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bits = [...secret.replace(/=+$/, '').toUpperCase()]
    .map(c => alphabet.indexOf(c).toString(2).padStart(5, '0')).join('');
  const key = Buffer.from(bits.match(/.{8}/g).map(b => parseInt(b, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(at / 30000)));
  const hash = createHmac('sha1', key).update(counter).digest();
  const offset = hash[hash.length - 1] & 15;
  return String((hash.readUInt32BE(offset) & 0x7fffffff) % 1e6).padStart(6, '0');
}
const checked = async request => {
  const { data, error } = await request;
  if (error) throw new Error(error.message);
  return data;
};
async function rejected(request, message) {
  const { error } = await request;
  assert.ok(error, 'Request unexpectedly succeeded: ' + message);
  if (message) assert.equal(error.message, message);
}

try {
  users.push((await checked(guest.auth.signInAnonymously())).user.id);
  // the moderator is a saved account (test fixture with a password) that
  // must pass the authenticator-app code before admin functions run (aal2)
  const moderatorEmail = `reports-admin-${randomUUID()}@example.com`;
  const moderatorPassword = randomBytes(24).toString('base64url');
  const created = await checked(service.auth.admin.createUser({ email: moderatorEmail, email_confirm: true,
    app_metadata: { demo_account: true, test_fixture: true } }));
  users.push(created.user.id);
  await checked(service.auth.admin.updateUserById(created.user.id, { password: moderatorPassword }));
  await checked(moderator.auth.signInWithPassword({ email: moderatorEmail, password: moderatorPassword }));
  await checked(service.from('admin_users').insert({ user_id: users[1] }));
  await rejected(moderator.rpc('admin_list_episode_reports'), 'FORBIDDEN');
  const factor = await checked(moderator.auth.mfa.enroll({ factorType: 'totp' }));
  await checked(moderator.auth.mfa.challengeAndVerify({ factorId: factor.id, code: totp(factor.totp.secret) }));
  console.log('PASS: an admin with the email sign-in alone is refused until the authenticator code');
  await checked(service.from('dramas').insert([
    { id: dramaId, title: '[TEST] Episode reports ' + dramaId, sort_order: 999999, is_published: true },
    { id: hiddenDramaId, title: '[TEST] Hidden report fixture', sort_order: 999999, is_published: false },
  ]));
  await checked(service.from('episodes').insert([
    { id: episodeId, drama_id: dramaId, episode_number: 7, video_url: 'https://example.com/test.mp4' },
    { id: hiddenEpisodeId, drama_id: hiddenDramaId, episode_number: 1, video_url: 'https://example.com/test.mp4' },
  ]));
  const body = { p_episode_id: episodeId, p_kind: 'audio', p_description: 'Sound stops at 1:15', p_position_seconds: 75, p_platform: 'ios' };

  await rejected(unauthenticated.rpc('submit_episode_report', body));
  const reportId = await checked(guest.rpc('submit_episode_report', body));
  const duplicate = await checked(guest.rpc('submit_episode_report', body));
  assert.equal(duplicate, reportId, 'Retry must return the same report');
  await rejected(guest.from('episode_reports').select('*'));
  await rejected(guest.from('episode_reports').insert({ user_id: users[0], episode_id: episodeId, drama_id: dramaId, drama_title: 'Forged', episode_number: 7, kind: 'audio', platform: 'ios' }));
  await rejected(guest.from('episode_reports').update({ status: 'resolved' }).eq('id', reportId));
  await rejected(guest.rpc('admin_list_episode_reports'), 'FORBIDDEN');
  await rejected(guest.rpc('admin_update_episode_report', { p_report_id: reportId, p_status: 'resolved' }), 'FORBIDDEN');
  console.log('PASS: anonymous denial, authenticated guest submission, duplicate protection and private access');

  for (const [change, error] of [
    [{ p_kind: 'unknown' }, 'BAD_REPORT_KIND'],
    [{ p_kind: 'other', p_description: ' ' }, 'BAD_REPORT_DESCRIPTION'],
    [{ p_description: 'x'.repeat(1001) }, 'BAD_REPORT_DESCRIPTION'],
    [{ p_position_seconds: -1 }, 'BAD_REPORT_POSITION'],
    [{ p_platform: 'invalid' }, 'BAD_REPORT_PLATFORM'],
    [{ p_episode_id: randomUUID() }, 'EPISODE_NOT_FOUND'],
    [{ p_episode_id: hiddenEpisodeId }, 'EPISODE_NOT_FOUND'],
  ]) await rejected(guest.rpc('submit_episode_report', { ...body, ...change }), error);
  console.log('PASS: invalid fields, missing episodes and unpublished dramas rejected');

  const page = await checked(moderator.rpc('admin_list_episode_reports', { p_status: 'new', p_limit: 100 }));
  const report = page.items.find(r => r.id === reportId);
  assert.ok(report);
  assert.equal(report.episode_number, 7);
  assert.equal(report.position_seconds, 75);
  assert.equal(report.drama_id, dramaId);
  assert.equal(report.user_id, users[0]);
  await checked(moderator.rpc('admin_update_episode_report', {
    p_report_id: reportId, p_status: 'in_progress', p_admin_note: 'Checking the audio track',
  }));
  let saved = await checked(service.from('episode_reports').select('*').eq('id', reportId).single());
  assert.equal(saved.status, 'in_progress');
  assert.equal(saved.updated_by, users[1]);
  await checked(moderator.rpc('admin_update_episode_report', {
    p_report_id: reportId, p_status: 'resolved', p_admin_note: 'Audio corrected',
  }));
  const resolved = await checked(moderator.rpc('admin_list_episode_reports', { p_status: 'resolved' }));
  assert.ok(resolved.items.some(r => r.id === reportId && r.admin_note === 'Audio corrected'));
  await rejected(moderator.rpc('admin_update_episode_report', { p_report_id: reportId, p_status: 'bad' }), 'BAD_REPORT_STATUS');
  await rejected(moderator.rpc('admin_list_episode_reports', { p_limit: 101 }), 'BAD_REPORT_PAGE');
  console.log('PASS: admin listing, state transitions, notes and audit attribution');

  for (let i = 1; i < 10; i++) {
    await checked(guest.rpc('submit_episode_report', { ...body, p_description: 'Distinct test report ' + i }));
  }
  await rejected(guest.rpc('submit_episode_report', { ...body, p_description: 'Over the hourly limit' }), 'TOO_MANY_REPORTS');
  assert.equal(await checked(guest.rpc('submit_episode_report', body)), reportId, 'Idempotent retry remains available at the rate limit');
  const one = await checked(moderator.rpc('admin_list_episode_reports', { p_status: 'all', p_limit: 1 }));
  assert.equal(one.items.length, 1);
  assert.ok(one.total >= 10);
  console.log('PASS: rate limit, retry at the limit and pagination');

  await checked(service.from('episodes').delete().eq('id', episodeId));
  saved = await checked(service.from('episode_reports').select('*').eq('id', reportId).single());
  assert.equal(saved.episode_id, null);
  assert.equal(saved.episode_number, 7);
  assert.ok(saved.drama_title.includes('[TEST]'));
  console.log('PASS: support history survives deletion of the source episode');
} finally {
  // Only this run's fixtures; never remove pre-existing reports or accounts.
  if (users.length) await checked(service.from('episode_reports').delete().in('user_id', users));
  await checked(service.from('dramas').delete().in('id', [dramaId, hiddenDramaId]));
  for (const id of users) await checked(service.auth.admin.deleteUser(id));
}
console.log('All episode report checks passed; test fixtures cleaned up.');
