// Preserve local upload settings; replace only the explicit DEMO bank settings.
import { parseEnv } from 'node:util';
import { readFileSync, writeFileSync, chmodSync } from 'node:fs';
import { execFileSync, spawn } from 'node:child_process';
import { homedir } from 'node:os';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { startSupabaseLoopback } from './start-supabase-loopback.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const supabase = path.join(root, 'node_modules/.bin/supabase');
const configDir = path.join(root, 'supabase/functions');

async function startWebDemoStack() {
  const smtpPath = process.env.DRAMARU_SMTP_ENV_FILE ?? path.join(homedir(), '.config/dramaru.com/.env');
  const smtp = parseEnv(readFileSync(smtpPath, 'utf8'));
  if (smtp.SMTP_HOST !== 'smtp.yandex.com' || smtp.SMTP_PORT !== '465' ||
    !smtp.SMTP_USER || !smtp.SMTP_PASS || !smtp.SMTP_ADMIN_EMAIL) {
    throw new Error('The saved Yandex SMTP settings must include host, port 465, username, password and sender address');
  }

  const project = 'phim-ngan-ai';
  const network = `${project}-web-demo`;
  const docker = (args) => execFileSync('docker', args, { encoding: 'utf8' }).trim();
  const auth = docker(['ps', '--filter', `name=^supabase_auth_${project}$`, '--format', '{{.Names}}']);
  if (auth && (docker(['inspect', '--format', '{{.HostConfig.NetworkMode}}', auth]) !== network ||
    docker(['port', `supabase_kong_${project}`, '8000/tcp']) !== '127.0.0.1:54321')) {
    throw new Error('Run npm run stop to stop the regular Supabase stack before starting the web DEMO');
  }
  if (!docker(['network', 'ls', '--filter', `name=^${network}$`, '--format', '{{.Name}}'])) {
    docker(['network', 'create', '--driver', 'bridge', network]);
  }

  const networkArgs = ['--network-id', network];
  const env = {
    ...process.env,
    SUPABASE_LOCAL_SMTP_ENABLED: 'false',
    SUPABASE_AUTH_SITE_URL: 'http://127.0.0.1:8080',
    SUPABASE_AUTH_EMAIL_MAX_FREQUENCY: '60s',
    SUPABASE_AUTH_EMAIL_SMTP_ENABLED: 'true',
    SUPABASE_AUTH_EMAIL_SMTP_HOST: smtp.SMTP_HOST,
    SUPABASE_AUTH_EMAIL_SMTP_PORT: smtp.SMTP_PORT,
    SUPABASE_AUTH_EMAIL_SMTP_USER: smtp.SMTP_USER,
    SUPABASE_AUTH_EMAIL_SMTP_PASS: smtp.SMTP_PASS,
    SUPABASE_AUTH_EMAIL_SMTP_ADMIN_EMAIL: smtp.SMTP_ADMIN_EMAIL,
    SUPABASE_AUTH_EMAIL_SMTP_SENDER_NAME: smtp.SMTP_SENDER_NAME || 'DramaRU',
  };
  await startSupabaseLoopback(supabase, ['start', ...networkArgs, '--exclude',
    'realtime,storage-api,imgproxy,logflare,vector,supavisor,edge-runtime,mailpit'], { cwd: root, env }, project);
  const containers = docker(['ps', '--filter', `label=com.supabase.cli.project=${project}`, '--format', '{{.Names}}']).split('\n');
  const ports = docker(['inspect', '--format', '{{json .NetworkSettings.Ports}}', ...containers]).split('\n');
  if (ports.some(line => Object.values(JSON.parse(line) ?? {}).flat().some(binding =>
    binding && binding.HostIp !== '127.0.0.1')) || containers.includes(`supabase_inbucket_${project}`)) {
    execFileSync(supabase, ['stop', '--project-id', project], { cwd: root, stdio: 'ignore' });
    throw new Error('The web DEMO requires loopback-only ports and Mailpit disabled');
  }
  console.log('Local web DEMO uses Yandex SMTP for OTP.');
  return networkArgs;
}

const local = parseEnv(readFileSync(path.join(configDir, '.env.local'), 'utf8'));
const demo = parseEnv(readFileSync(path.join(configDir, '.env.tkassa-demo'), 'utf8'));
if (!demo.TKASSA_TERMINAL_KEY?.endsWith('DEMO') || demo.TKASSA_TERMINAL_KEY === 'LocalTestDEMO' ||
  !demo.TKASSA_PASSWORD || demo.TKASSA_PASSWORD === 'local-test-password' ||
  demo.TKASSA_DEV_AUTOCONFIRM !== 'false' || demo.IAP_ALLOW_UNVERIFIED !== 'false') {
  throw new Error('Configure the bank DEMO terminal and disable automatic confirmation first');
}
if (!['https://securepay.tinkoff.ru', 'https://rest-api-test.tinkoff.ru'].includes(demo.TKASSA_API_URL)) {
  throw new Error('Only official T-Bank endpoints are allowed');
}
const networkArgs = process.argv.includes('--yandex-otp') ? await startWebDemoStack() : [];
const merged = { ...local };
for (const [key, value] of Object.entries(demo)) {
  if (key.startsWith('TKASSA_') || key === 'IAP_ALLOW_UNVERIFIED') merged[key] = value;
}
// the DEMO terminal only sells in demo mode; never "true" (live) here
merged.TKASSA_CHECKOUT_ENABLED = 'demo';
const active = path.join(configDir, '.env.active-demo');
writeFileSync(active, Object.entries(merged).map(([key, value]) => `${key}=${JSON.stringify(value)}`).join('\n') + '\n', { mode: 0o600 });
chmodSync(active, 0o600);
console.log('Serving bank DEMO mode: automatic payment confirmation disabled; local upload configuration preserved.');
const child = spawn(supabase,
  ['functions', 'serve', ...networkArgs, '--env-file', active], { cwd: root, stdio: 'inherit' });
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => child.kill(signal));
child.on('exit', (code) => { process.exitCode = code ?? 1; });
