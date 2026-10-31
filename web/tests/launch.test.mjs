import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import test from 'node:test';
import { parseHTML } from 'linkedom';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const tick = async () => { for (let i = 0; i < 8; i++) await new Promise(setImmediate); };

async function page(name, { user = null, rpc = async () => ({ data: null }) } = {}) {
  const { window, document } = parseHTML(`<html><body>${readFileSync(path.join(WEB, 'src/pages', name + '.html'), 'utf8')}</body></html>`);
  const calls = [];
  window.HTMLElement.prototype.focus = () => {};
  window.SITE_CONFIG = { CHECKOUT_ENABLED: false };
  window.supabase = { createClient: () => ({
    auth: { getSession: async () => ({ data: { session: user ? { user } : null } }) },
    rpc,
    from: () => { calls.push('products'); throw new Error('Paused checkout must not fetch offers'); },
    functions: { invoke: async () => { calls.push('payment'); throw new Error('Paused checkout must not invoke payments'); } },
  }) };
  const context = vm.createContext({ window, document, Node: window.Node, console,
    location: new URL(`http://localhost/${name}/`), URL, URLSearchParams,
    history: { replaceState() {} }, localStorage: { getItem: () => null },
  });
  const modules = new Map();
  const load = (file) => {
    if (!modules.has(file)) modules.set(file, new vm.SourceTextModule(readFileSync(file, 'utf8'), { context, identifier: file }));
    return modules.get(file);
  };
  const entry = load(path.join(WEB, 'src/assets/js', name + '.js'));
  await entry.link((name, ref) => load(path.resolve(path.dirname(ref.identifier), name)));
  await entry.evaluate(); await tick();
  return { window, calls, $: (selector) => document.querySelector(selector) };
}

test('paused checkout stays unavailable for guests and signed-in users, including form submission', async () => {
  for (const user of [null, { id: 'viewer', email: 'viewer@example.invalid' }]) {
    const p = await page('vip', { user });
    assert.equal(p.$('#buy-form').hidden, true);
    assert.equal(p.$('#checkout-paused').hidden, false);
    p.$('#buy-form').dispatchEvent(new p.window.Event('submit', { cancelable: true }));
    await tick();
    assert.deepEqual(p.calls, []);
  }
});

test('a late search response cannot replace a newer search or repopulate a cleared search', async () => {
  const pending = [];
  const p = await page('search', { rpc: () => new Promise((resolve) => pending.push(resolve)) });
  const submit = async (query) => {
    p.$('#q').value = query;
    p.$('#search-form').dispatchEvent(new p.window.Event('submit', { cancelable: true }));
    await tick();
  };
  await submit('старый');
  await submit('новый');
  pending[1]({ data: [] }); await tick();
  assert.match(p.$('#results').textContent, /новый/);
  pending[0]({ data: [] }); await tick();
  assert.match(p.$('#results').textContent, /новый/);
  await submit('запрос');
  await submit('');
  pending[2]({ data: [] }); await tick();
  assert.equal(p.$('#results').textContent, '');
});
