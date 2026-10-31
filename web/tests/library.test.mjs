import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import test from 'node:test';
import { parseHTML } from 'linkedom';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tick = async () => { for (let i = 0; i < 8; i++) await new Promise(setImmediate); };

async function library({ guest = false, offline = false } = {}) {
  const { window, document } = parseHTML(`<html><body>${readFileSync(path.join(WEB, 'src/pages/my.html'), 'utf8')}</body></html>`);
  const state = { offline, resume: [], mine: [] };
  window.SITE_CONFIG = {};
  window.supabase = { createClient: () => ({
    auth: { getSession: async () => ({ data: { session: guest ? null : { user: { id: 'viewer' } } } }) },
    rpc: async (name) => state.offline ? { error: { message: 'offline' } }
      : { data: name === 'get_continue_watching' ? state.resume : state.mine },
  }) };
  const context = vm.createContext({ window, document, Node: window.Node,
    location: new URL('http://localhost/my/'), URL, URLSearchParams,
    localStorage: { getItem: () => null },
  });
  const modules = new Map();
  const load = (filename) => {
    if (!modules.has(filename)) modules.set(filename, new vm.SourceTextModule(readFileSync(filename, 'utf8'), { context, identifier: filename }));
    return modules.get(filename);
  };
  const entry = load(path.join(WEB, 'src/assets/js/my.js'));
  await entry.link((name, ref) => load(path.resolve(path.dirname(ref.identifier), name)));
  await entry.evaluate(); await tick();
  return { state, $: (s) => document.querySelector(s) };
}

test('a network failure is not shown as an empty library; retry restores the saved episode', async () => {
  const p = await library({ offline: true });
  assert.equal(p.$('#my-error').hidden, false);
  assert.equal(p.$('#my-empty').hidden, true);
  assert.equal(p.$('#my-loading').hidden, true);
  p.state.offline = false;
  p.state.resume = [{ episode_number: 2, drama_meta: { drama_id: 'example', drama_title: 'Сериал', age_rating: 16 } }];
  p.$('#my-retry').click(); await tick();
  assert.equal(p.$('#my-error').hidden, true);
  assert.equal(p.$('#my-continue').hidden, false);
  assert.match(p.$('#continue-grid a').href, /ep=2&resume=1$/);
});

test('an actually empty library and a guest remain distinct states', async () => {
  const empty = await library();
  assert.equal(empty.$('#my-empty').hidden, false);
  assert.equal(empty.$('#my-error').hidden, true);
  const guest = await library({ guest: true });
  assert.equal(guest.$('#my-guest').hidden, false);
  assert.equal(guest.$('#my-empty').hidden, true);
  assert.equal(guest.$('#my-error').hidden, true);
});
