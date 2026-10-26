// Native Android regression check against the local stack. The only account
// this script changes/deletes is the disposable fixture it creates below.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import { tmpdir, homedir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createClient } from '@supabase/supabase-js';

const root = fileURLToPath(new URL('../', import.meta.url));
const app = fileURLToPath(new URL('../../app/', import.meta.url));
const device = process.env.ANDROID_TEST_DEVICE || 'emulator-5554';
assert.match(device, /^emulator-\d+$/, 'Only run on a disposable Android emulator');
const adb = process.env.ADB || join(process.env.ANDROID_HOME ||
  join(homedir(), 'Library/Android/sdk'), 'platform-tools/adb');
const output = execFileSync(join(root, 'node_modules/.bin/supabase'), ['status', '-o', 'env'],
  { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
const env = name => output.match(new RegExp('^' + name + '="?([^"\\n]*)"?$', 'm'))?.[1];
assert.equal(env('API_URL'), 'http://127.0.0.1:54321');
const options = { auth: { persistSession: false, autoRefreshToken: false } };
const service = createClient(env('API_URL'), env('SERVICE_ROLE_KEY'), options);
const viewer = createClient(env('API_URL'), env('PUBLISHABLE_KEY') || env('ANON_KEY'), options);
const fixture = randomUUID();
const email = `android-parity-${fixture}@dramaru.test`;
const password = randomBytes(24).toString('base64url');
const marker = `ANDROID_PARITY_${fixture}`;
const directory = await mkdtemp(join(tmpdir(), 'dramaru-android-parity-'));
let userId;
let completed = false;
const checked = async request => {
  const { data, error } = await request;
  if (error) throw new Error(error.message);
  return data;
};
try {
  const created = await checked(service.auth.admin.createUser({ email, email_confirm: true,
    app_metadata: { demo_account: true, test_fixture: fixture } }));
  userId = created.user.id;
  await checked(service.auth.admin.updateUserById(userId, { password }));
  await checked(viewer.auth.signInWithPassword({ email, password }));
  const versions = await (await fetch('http://127.0.0.1:8080/legal-versions.json')).json();
  // Synthetic consent fixture for this test identity, never a real viewer.
  await checked(viewer.rpc('record_consent', { p_type: 'pd_processing',
    p_version: versions.consent.version, p_source: 'android', p_granted: true }));
  const wallet = await checked(viewer.rpc('get_my_wallet'));
  const reward = await checked(viewer.rpc('get_checkin_status'));
  const dramas = await checked(service.from('dramas').select('id,title')
    .eq('is_published', true).lte('age_rating', 16).order('created_at').limit(1));
  assert.ok(dramas.length, 'Need one published drama rated 16+ or lower for playback');
  const config = JSON.parse(await readFile(join(app, 'env/local-android.json'), 'utf8'));
  assert.equal(config.SUPABASE_URL, 'http://10.0.2.2:54321');
  await writeFile(join(directory, 'env.json'), JSON.stringify({ ...config,
    PARITY_EMAIL: email, PARITY_PASSWORD: password, PARITY_MARKER: marker,
    PARITY_DRAMA_ID: dramas[0].id, PARITY_DRAMA_TITLE: dramas[0].title,
    PARITY_INITIAL_COINS: String(wallet.coins), PARITY_REWARD: String(reward.next_reward),
  }), { mode: 0o600 });
  console.log('Running Android parity checks with an isolated local account.');
  const code = await new Promise((resolve, reject) => {
    const child = spawn('flutter', ['test', 'integration_test/android_parity_test.dart',
      '-d', device, `--dart-define-from-file=${join(directory, 'env.json')}`],
      { cwd: app, env: process.env, stdio: ['ignore', 'pipe', 'inherit'] });
    let recent = '';
    let granted = false;
    child.stdout.on('data', chunk => {
      process.stdout.write(chunk);
      recent = (recent + chunk.toString()).slice(-4096);
      if (!granted && recent.includes('ANDROID_PARITY_PERMISSION_READY')) {
        granted = true;
        try {
          execFileSync(adb, ['-s', device, 'shell', 'pm', 'grant',
            'com.phimnganai.phim_ngan_ai', 'android.permission.POST_NOTIFICATIONS']);
        } catch (error) {
          console.error('Could not grant notification permission to the test package:', error.message);
          child.kill('SIGTERM');
        }
      }
    });
    child.on('error', reject);
    child.on('close', resolve);
  });
  assert.equal(code, 0, 'Android integration test failed');
  const reports = await checked(service.from('episode_reports')
    .select('description,platform,status,drama_id').eq('user_id', userId));
  assert.equal(reports.length, 1);
  assert.equal(reports[0].description, marker);
  assert.equal(reports[0].platform, 'android');
  assert.equal(reports[0].status, 'new');
  assert.equal(reports[0].drama_id, dramas[0].id);
  console.log('PASS: Android report reached the admin queue with the correct episode platform.');
  completed = true;
} finally {
  if (userId) {
    await checked(service.from('episode_reports').delete().eq('user_id', userId));
    await checked(service.auth.admin.deleteUser(userId));
  }
  await rm(directory, { recursive: true, force: true });
  console.log('Removed the temporary account, report and test credentials.');
}
if (completed) console.log('PASS: Android parity checks complete. Reinstall the normal app after this test.');
