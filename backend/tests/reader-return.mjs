// iOS Simulator only, with disposable local fixtures and no bank calls.
// --spend: inline coin unlocking; --coins: access bought while the reader is away.
import assert from 'node:assert/strict';
import { execFileSync, spawn } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createClient } from '@supabase/supabase-js';

const root = fileURLToPath(new URL('../', import.meta.url));
const app = fileURLToPath(new URL('../../app/', import.meta.url));
const device = process.env.READER_TEST_DEVICE || '8D45126A-1179-481A-81DF-0E44C1ABF187';
const simulators = JSON.parse(execFileSync('xcrun', ['simctl', 'list', 'devices', 'available', '--json'], { encoding: 'utf8' }));
assert.ok(Object.values(simulators.devices).flat().some(d => d.udid === device && d.state === 'Booted'), 'Use a booted iOS simulator, never a real phone');
const output = execFileSync(join(root, 'node_modules/.bin/supabase'), ['status', '-o', 'env'],
  { cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
const env = name => output.match(new RegExp('^' + name + '="?([^"\\n]*)"?$', 'm'))?.[1];
assert.equal(env('API_URL'), 'http://127.0.0.1:54321');
const options = { auth: { persistSession: false, autoRefreshToken: false } };
const service = createClient(env('API_URL'), env('SERVICE_ROLE_KEY'), options);
const viewer = createClient(env('API_URL'), env('PUBLISHABLE_KEY') || env('ANON_KEY'), options);
const fixture = randomUUID();
const coinAccess = process.argv.includes('--coins');
const spendCoins = process.argv.includes('--spend');
const episodeId = randomUUID();
const email = `reader-return-${fixture}@dramaru.test`;
const password = randomBytes(24).toString('base64url');
const title = `[TEST] Reader return ${fixture.slice(0, 8)}`;
const directory = await mkdtemp(join(tmpdir(), 'dramaru-reader-return-'));
let userId;
let grantError;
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
  await checked(viewer.rpc('record_consent', { p_type: 'pd_processing',
    p_version: versions.consent.version, p_source: 'ios', p_granted: true }));
  const samples = await checked(service.from('episodes')
    .select('video_url,video_path,cover_url,duration_seconds,width,height').limit(1));
  assert.equal(samples.length, 1, 'Need one playable sample episode');
  await checked(service.from('dramas').insert({ id: fixture, title,
    is_published: true, age_rating: 16, free_episodes: 0, sort_order: 999999,
    cover_url: samples[0].cover_url }));
  await checked(service.from('episodes').insert({ ...samples[0], id: episodeId, drama_id: fixture, episode_number: 1 }));
  const config = {SUPABASE_URL: env('API_URL'),
    SUPABASE_ANON_KEY: env('PUBLISHABLE_KEY') || env('ANON_KEY'),
    SITE_URL: 'http://127.0.0.1:8080', PAYMENT_PROVIDER: 'tkassa'};
  await writeFile(join(directory, 'env.json'), JSON.stringify({ ...config,
    IOS_READER_MODE: String(!spendCoins), ENABLE_PURCHASES: 'false', ENABLE_DAILY_REWARDS: 'false',
    ENABLE_COIN_WALLET: String(spendCoins),
    IOS_ACCOUNT_LINK_URL: spendCoins ? '' : 'https://reader.example.test/account/',
    READER_TEST_EMAIL: email, READER_TEST_PASSWORD: password, READER_TEST_TITLE: title,
    READER_TEST_DRAMA: fixture, READER_TEST_COIN_ACCESS: String(coinAccess),
  }), { mode: 0o600 });
  const code = await new Promise((resolve, reject) => {
    const child = spawn('flutter', ['test', spendCoins ? 'integration_test/coin_spend_test.dart' : 'integration_test/reader_return_test.dart',
      '-d', device, `--dart-define-from-file=${join(directory, 'env.json')}`],
      { cwd: app, env: process.env, stdio: ['ignore', 'pipe', 'inherit'] });
    let recent = '';
    let granted = false;
    child.stdout.on('data', chunk => {
      process.stdout.write(chunk);
      recent = (recent + chunk.toString()).slice(-4096);
      if (!granted && recent.includes('READER_RETURN_GRANT_READY')) {
        granted = true;
        const grant = coinAccess
          ? checked(viewer.rpc('unlock_episodes', {p_drama_id: fixture,
              p_episode_ids: [episodeId]}))
          : checked(service.from('profiles').update({ vip_until: new Date(Date.now() + 86400000).toISOString() })
            .eq('id', userId));
        grant.catch(error => { grantError = error; child.kill('SIGTERM'); });
      }
    });
    child.on('error', reject); child.on('close', resolve);
  });
  if (grantError) throw grantError;
  assert.equal(code, 0, 'Reader return integration failed');
  console.log(spendCoins ? 'PASS: inline button debited once and started playback; entering the episode and VIP never charged.'
    : `PASS: returning to the reader app refreshed ${coinAccess ? 'the episode opened with coins elsewhere' : 'VIP'} and started playback.`);
} finally {
  await checked(service.from('dramas').delete().eq('id', fixture));
  if (userId) await checked(service.auth.admin.deleteUser(userId));
  await rm(directory, { recursive: true, force: true });
  console.log('Removed only the temporary reader account, drama and test credentials. Reinstall the normal simulator app.');
}
