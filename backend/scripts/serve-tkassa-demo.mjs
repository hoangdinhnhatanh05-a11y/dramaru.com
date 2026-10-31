// Preserve local upload settings; replace only the explicit DEMO bank settings.
import { parseEnv } from 'node:util';
import { readFileSync, writeFileSync, chmodSync } from 'node:fs';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import path from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const configDir = path.join(root, 'supabase/functions');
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
const merged = { ...local };
for (const [key, value] of Object.entries(demo)) {
  if (key.startsWith('TKASSA_') || key === 'IAP_ALLOW_UNVERIFIED') merged[key] = value;
}
const active = path.join(configDir, '.env.active-demo');
writeFileSync(active, Object.entries(merged).map(([key, value]) => `${key}=${JSON.stringify(value)}`).join('\n') + '\n', { mode: 0o600 });
chmodSync(active, 0o600);
console.log('Serving bank DEMO mode: automatic payment confirmation disabled; local upload configuration preserved.');
const child = spawn(path.join(root, 'node_modules/.bin/supabase'),
  ['functions', 'serve', '--env-file', active], { cwd: root, stdio: 'inherit' });
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => child.kill(signal));
child.on('exit', (code) => { process.exitCode = code ?? 1; });
