// Local integration checks; all users, dramas and reports created here are removed.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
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
const unauthenticated = createClient(url, publicKey, options);
const dramaId = randomUUID();
const hiddenDramaId = randomUUID();
let userId;
const checked = async request => {
  const { data, error } = await request;
  if (error) throw new Error(error.message);
  return data;
};
try {
  const result = await checked(guest.auth.signInAnonymously());
  userId = result.user.id;
  assert.ok((await unauthenticated.rpc('get_checkin_status')).error);
  assert.ok((await unauthenticated.rpc('get_reminder_drama', { p_drama_id: dramaId })).error);
  const before = await checked(guest.rpc('get_checkin_status'));
  assert.equal(before.claimed_today, false);
  assert.ok(Math.abs(Date.now() - Date.parse(before.next_claim_at)) < 10000);
  await checked(guest.rpc('claim_daily_checkin'));
  const after = await checked(guest.rpc('get_checkin_status'));
  assert.equal(after.claimed_today, true);
  const expected = execFileSync('docker', ['exec', 'supabase_db_phim-ngan-ai', 'psql',
    '-U', 'postgres', '-d', 'postgres', '-tAc',
    "select extract(epoch from ((public._today()+1)::timestamp at time zone coalesce(public._setting('timezone') #>> '{}','Europe/Moscow')))"],
    { encoding: 'utf8' }).trim();
  assert.equal(Date.parse(after.next_claim_at), Number(expected) * 1000);
  assert.ok(after.next_reward > 0);
  assert.ok(Array.isArray(after.rewards));
  console.log('PASS: reward availability matches the server reset, existing reward fields preserved, unauthenticated calls denied');

  await checked(service.from('dramas').insert([
    { id: dramaId, title: '[TEST] Notification routing', sort_order: 999999, is_published: true },
    { id: hiddenDramaId, title: '[TEST] Hidden notification target', sort_order: 999999, is_published: false },
  ]));
  const visible = await checked(guest.rpc('get_reminder_drama', { p_drama_id: dramaId }));
  assert.equal(visible.drama_id, dramaId);
  assert.equal(visible.drama_title, '[TEST] Notification routing');
  assert.equal(visible.video_url, undefined);
  assert.equal(await checked(guest.rpc('get_reminder_drama', { p_drama_id: hiddenDramaId })), null);
  await checked(service.from('dramas').delete().eq('id', dramaId));
  assert.equal(await checked(guest.rpc('get_reminder_drama', { p_drama_id: dramaId })), null);
  console.log('PASS: notification targets resolve only current published metadata; hidden/deleted dramas return null');
} finally {
  await checked(service.from('dramas').delete().in('id', [dramaId, hiddenDramaId]));
  if (userId) await checked(service.auth.admin.deleteUser(userId));
  console.log('Cleaned temporary notification fixtures and account.');
}
