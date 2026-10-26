// End-to-end test of the website against the LOCAL Supabase stack, in headless Chromium.
//
// Needs: backend running (npm run start + npm run functions, with TKASSA_DEV_AUTOCONFIRM=true in
// supabase/functions/.env.local), the site built (npm run build) and served on http://127.0.0.1:8080
// (npm run serve). Playwright is installed OUTSIDE the repo:
//
//   mkdir -p ~/pw && cd ~/pw && npm i playwright@1.49.1 && npx playwright install chromium
//   PLAYWRIGHT_DIR=~/pw SHOTS=/tmp/shots node web/tests/e2e.mjs
//
// CHANNEL=chrome uses the installed Google Chrome instead of downloading Chromium (headless, with a
// throwaway profile: your own Chrome data is not touched).
//
// It creates a fresh e-mail address each run, reads the login code from Mailpit, buys a VIP pass in
// the local auto-confirm mode, then deletes the account again.

import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const SITE = process.env.SITE ?? 'http://127.0.0.1:8080';
const MAILPIT = process.env.MAILPIT ?? 'http://127.0.0.1:54324';
const SHOTS = process.env.SHOTS;
const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DIST = path.join(WEB, 'dist');

if (!process.env.PLAYWRIGHT_DIR) {
  console.error('Set PLAYWRIGHT_DIR to the folder where playwright is installed (see the top of this file).');
  process.exit(2);
}
const { chromium } = createRequire(path.join(path.resolve(process.env.PLAYWRIGHT_DIR), 'package.json'))('playwright');

let passed = 0;
async function step(name, fn) {
  process.stdout.write(`- ${name} ... `);
  await fn();
  passed += 1;
  console.log('ok');
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const files = (dir) => readdirSync(dir).flatMap((n) => {
  const p = path.join(dir, n);
  return statSync(p).isDirectory() ? files(p) : [p];
});
const { OTP_LENGTH } = JSON.parse(readFileSync(path.join(DIST, 'assets/config.js'), 'utf8')
  .replace(/^window\.SITE_CONFIG = Object\.freeze\(/, '').replace(/\);\s*$/, ''));

// newest login code mailed to this address after `after` (local Auth delivers to Mailpit)
async function emailCode(address, after) {
  const code = new RegExp(`\\b(\\d{${OTP_LENGTH}})\\b`);
  for (let i = 0; i < 30; i += 1) {
    const res = await fetch(`${MAILPIT}/api/v1/search?query=${encodeURIComponent(`to:"${address}"`)}`);
    const { messages = [] } = await res.json();
    const fresh = messages.find((m) => new Date(m.Created) > after);
    if (fresh) {
      const message = await (await fetch(`${MAILPIT}/api/v1/message/${fresh.ID}`)).json();
      const found = `${message.Subject}\n${message.Text}`.match(code)?.[1];
      if (found) return found;
    }
    await sleep(500);
  }
  throw new Error(`no login code for ${address} in Mailpit`);
}

// the site's CSP forbids eval, so page.waitForFunction cannot run there: poll with evaluate instead
async function waitPlaying(page, seconds = 20) {
  for (let i = 0; i < seconds * 4; i += 1) {
    if (await page.evaluate(() => document.querySelector('#video').currentTime > 0.5)) return;
    await sleep(250);
  }
  throw new Error('the video did not start playing');
}

async function shot(page, name) {
  if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `${name}.png`), fullPage: true });
}

// ------------------------------------------------------------------ static checks (no browser)

await step('published files: CSP on every page, no inline or foreign scripts, no innerHTML', async () => {
  const html = files(DIST).filter((f) => f.endsWith('.html'));
  // 13 site pages + 5 legal documents twice (site and /doc/) + /doc/support/, /doc/, /doc/404.html
  assert.equal(html.length, 26, 'pages built');
  for (const f of html) {
    const text = readFileSync(f, 'utf8');
    const rel = path.relative(DIST, f);
    assert.match(text, /http-equiv="Content-Security-Policy" content="default-src &#39;self&#39;; script-src &#39;self&#39;/, `${rel}: CSP`);
    assert.doesNotMatch(text, /<script(?![^>]*\bsrc=)[^>]*>/, `${rel}: inline script`);
    assert.doesNotMatch(text, /<script[^>]+src="(https?:)?\/\/|<link rel="stylesheet" href="(https?:)?\/\//, `${rel}: script/style from another host`);
    assert.doesNotMatch(text, /\son[a-z]+="/i, `${rel}: inline event handler`);
  }
  for (const f of files(path.join(WEB, 'src/assets/js'))) {
    const code = readFileSync(f, 'utf8').replace(/\/\/.*$/gm, ''); // comments may mention them
    assert.doesNotMatch(code, /innerHTML|outerHTML|insertAdjacentHTML|document\.write|eval\(|new Function/, f);
  }
});

await step('iOS copies under /doc/: no scripts, only links inside /doc/', async () => {
  for (const f of files(path.join(DIST, 'doc'))) {
    const text = readFileSync(f, 'utf8');
    assert.doesNotMatch(text, /<script/, f);
    for (const [, href] of text.matchAll(/href="([^"]*)"/g)) {
      if (href.startsWith('/')) assert.match(href, /^\/(doc|assets)\//, `${f}: ${href}`);
    }
    assert.doesNotMatch(text, /Оплатить|Оформить (VIP|ВИП)|Купить/, f);
  }
});

// ------------------------------------------------------------------ browser

const browser = await chromium.launch({ channel: process.env.CHANNEL || undefined });
const context = await browser.newContext({ viewport: { width: 390, height: 844 }, locale: 'ru-RU' });
const page = await context.newPage();
const problems = [];
page.on('console', (m) => {
  if (m.type() !== 'error') return;
  const url = m.location()?.url ?? '';
  // expected API answers: a wrong code (400/403/422), an order that is not ours (404 from
  // tkassa-init), the deleted account's session (401 from tkassa-init), the missing-page test.
  // CSP violations and script errors are not expected.
  if (/status of (400|403|422)/.test(m.text()) && url.includes(':54321/')) return;
  if (/status of (401|404)/.test(m.text()) && url.includes('/functions/v1/tkassa-init')) return;
  if (/status of 404/.test(m.text()) && url.includes('/no-such-page')) return;
  problems.push(`${m.text()} ${url}`);
});
page.on('pageerror', (e) => problems.push(String(e)));

const email = `web-e2e-${Date.now()}@example.ru`;

try {
  let dramaId;
  await step('home: phone grid instead of the banner, rows of series, the "Главная" tab is active', async () => {
    await page.goto(`${SITE}/`);
    await page.locator('#popular .grid3 .dcard').first().waitFor();
    assert.ok(await page.locator('#popular .dcard').count() <= 9, 'at most 9 in the phone grid');
    assert.equal(await page.locator('#hero').isVisible(), false, 'no banner on a phone');
    assert.ok(await page.locator('#rows .row').count() >= 3, 'rows of series');
    assert.equal(await page.locator('.tabs a[aria-current="page"]').textContent(), 'Главная');
    dramaId = new URL(await page.locator('#popular .dcard').first().getAttribute('href'), SITE).searchParams.get('id');
    await shot(page, '01-home');
    // a wide screen keeps the banner and the ranked Top-10 row, and hides the phone grid
    await page.setViewportSize({ width: 1280, height: 800 });
    await page.locator('.hero-slide .btn-primary').first().waitFor();
    assert.equal(await page.locator('#popular').isVisible(), false);
    await page.locator('.cards-ranked').waitFor();
    await page.setViewportSize({ width: 390, height: 844 });
  });

  await step('genres: a chip filters the catalog, sort tabs work', async () => {
    await page.goto(`${SITE}/catalog/`);
    await page.locator('#chips .chip').nth(1).waitFor();
    const genre = await page.locator('#chips .chip').nth(1).textContent();
    await page.locator('#chips .chip').nth(1).click();
    await page.waitForURL(/\?tag=/);
    await page.locator('#grid .dcard').first().waitFor();
    assert.equal(await page.locator('#catalog-title').textContent(), genre);
    for (const tags of await page.locator('#grid .dcard-tags').allTextContents()) assert.ok(tags.length > 0);
    await page.goto(`${SITE}/catalog/?sort=top`);
    await page.locator('#grid .dcard').first().waitFor();
    assert.equal(await page.locator('.tabs a[aria-current="page"]').textContent(), 'Топ');
    await shot(page, '01-catalog');
  });

  await step('search finds series by genre', async () => {
    await page.goto(`${SITE}/search/?q=${encodeURIComponent('Месть')}`);
    await page.locator('#results .dcard').first().waitFor();
  });

  await step('series page: episodes, the first ones free, the rest locked for a guest', async () => {
    await page.goto(`${SITE}/drama/?id=${dramaId}`);
    await page.locator('.episodes a').first().waitFor();
    assert.ok(await page.locator('.episodes a:not(.is-locked)').count() >= 1, 'free episodes');
    assert.ok(await page.locator('.episodes a.is-locked').count() >= 1, 'locked episodes');
    await shot(page, '01-drama');
  });

  let lockedEp;
  await step('watch: a free episode plays; a locked one shows the VIP notice and has no video', async () => {
    await page.goto(`${SITE}/watch/?id=${dramaId}&ep=1`);
    await page.locator('.episodes a').first().waitFor();
    assert.equal(await page.locator('#lock').isHidden(), true);
    await page.evaluate(() => { const v = document.querySelector('#video'); v.muted = true; return v.play().catch(() => {}); });
    await waitPlaying(page);
    // 436-FZ: the age mark shows in the frame at the start of the episode
    assert.match(await page.locator('#age-overlay:not([hidden])').textContent(), /^\d+\+$/);
    lockedEp = Number(new URL(await page.locator('.episodes a.is-locked').first().getAttribute('href'), SITE).searchParams.get('ep'));
    await page.locator('.episodes a.is-locked').first().click();
    await page.locator('#lock:not([hidden])').waitFor();
    const state = await page.evaluate(() => {
      const v = document.querySelector('#video');
      return { src: v.getAttribute('src'), ready: v.readyState };
    });
    assert.deepEqual(state, { src: null, ready: 0 }, 'nothing loaded in the player');
    // the real guarantee: the server never sends a guest the link of a locked episode
    const leaked = await page.evaluate(async ([c, id]) => {
      const client = window.supabase.createClient(c.SUPABASE_URL, c.SUPABASE_ANON_KEY);
      const { data } = await client.rpc('get_drama_list', { p_drama_id: id });
      return data.filter((e) => e.vip && e.play_url).length;
    }, [await page.evaluate(() => window.SITE_CONFIG), dramaId]);
    assert.equal(leaked, 0);
    await shot(page, '01-watch-locked');
  });

  await step('watch: pause shows the title and «Подробнее»; the sheet has the series and similar ones', async () => {
    await page.goto(`${SITE}/watch/?id=${dramaId}&ep=1`);
    await page.locator('.episodes a').first().waitFor();
    assert.equal(await page.locator('#paused').isHidden(), true, 'no panel before playing');
    await page.evaluate(() => { const v = document.querySelector('#video'); v.muted = true; return v.play().catch(() => {}); });
    await waitPlaying(page);
    await page.evaluate(() => document.querySelector('#video').pause());
    await page.locator('#paused:not([hidden])').waitFor();
    const title = await page.locator('.watch-drama').textContent();
    assert.equal(await page.locator('#paused-title').textContent(), title);
    assert.match(await page.locator('#paused-meta').textContent(), /^Серия 1 из \d+/);
    assert.doesNotMatch(await page.locator('#info').innerText(), /\bnull\b|undefined/);
    await page.locator('#paused-more').click();
    await page.locator('#details[open] #details-title').waitFor();
    assert.equal(await page.locator('#details-title').textContent(), title);
    await page.locator('#details .grid3 .dcard').first().waitFor();
    const similar = await page.locator('#details .grid3 .dcard').evaluateAll((cards) => cards.map((a) => a.getAttribute('href')));
    assert.ok(similar.length >= 6 && similar.length <= 12, `6 to 12 similar series, got ${similar.length}`);
    assert.ok(similar.every((href) => href.startsWith('/watch/') && !href.includes(dramaId)), 'other series, opened in the player');
    assert.equal(await page.evaluate(() => document.querySelector('#video').paused), true, 'video stays paused under the sheet');
    await shot(page, '01-watch-details');
    await page.getByRole('button', { name: '▶ Смотреть' }).click();
    assert.equal(await page.locator('#details').evaluate((d) => d.open), false);
    await page.locator('#paused[hidden]').waitFor({ state: 'attached' });
    assert.equal(await page.evaluate(() => document.querySelector('#video').paused), false, 'playing again');
  });

  await step('seasons: «Сезон N» badge, season switcher, last episode leads to the next season', async () => {
    const cfg = await page.evaluate(() => window.SITE_CONFIG);
    const res = await fetch(`${cfg.SUPABASE_URL}/rest/v1/dramas?select=id,season_group,season_number&season_group=not.is.null&order=season_group,season_number`, {
      headers: { apikey: cfg.SUPABASE_ANON_KEY },
    });
    const rows = await res.json();
    const group = rows.find((r) => rows.filter((x) => x.season_group === r.season_group).length > 1)?.season_group;
    if (!group) {
      process.stdout.write('(skipped: no series with several seasons in this database) ');
      return;
    }
    const [first, second] = rows.filter((r) => r.season_group === group);
    await page.goto(`${SITE}/drama/?id=${first.id}`);
    await page.locator('.seasons .chip').nth(1).waitFor();
    assert.equal(await page.locator('.seasons .chip[aria-current="page"]').textContent(), `Сезон ${first.season_number}`);
    await page.goto(`${SITE}/catalog/`);
    await page.locator(`.dcard[href*="${second.id}"] .dcard-season`).waitFor();
    // last episode of the first season: "next" goes to the second season, episode 1
    const episodes = await page.evaluate(async ([c, id]) => {
      const client = window.supabase.createClient(c.SUPABASE_URL, c.SUPABASE_ANON_KEY);
      return (await client.rpc('get_drama_list', { p_drama_id: id })).data.length;
    }, [cfg, first.id]);
    await page.goto(`${SITE}/watch/?id=${first.id}&ep=${episodes}`);
    await page.locator('#next', { hasText: `Сезон ${second.season_number}` }).waitFor();
    await page.click('#next');
    await page.waitForURL(new RegExp(`id=${second.id}&ep=1`));
  });

  await step('age marks: on every card; 18+ hidden from a guest until confirmed, direct link asks first', async () => {
    await page.goto(`${SITE}/catalog/`);
    await page.locator('#grid .dcard').first().waitFor();
    assert.equal(await page.locator('#grid .dcard').count(), await page.locator('#grid .dcard-age').count());
    const cfg = await page.evaluate(() => window.SITE_CONFIG);
    const adult = await (await fetch(`${cfg.SUPABASE_URL}/rest/v1/dramas?select=id,title&age_rating=eq.18&limit=1`, {
      headers: { apikey: cfg.SUPABASE_ANON_KEY },
    })).json();
    if (!adult.length) {
      process.stdout.write('(18+ part skipped: no 18+ series in this database) ');
      return;
    }
    const adultId = adult[0].id;
    assert.equal(await page.locator(`#grid .dcard[href*="${adultId}"]`).count(), 0, '18+ hidden in the catalog');
    const adultSearch = `${SITE}/search/?q=${encodeURIComponent(adult[0].title)}`;
    await page.goto(adultSearch);
    await page.locator('#results p.muted', { hasText: 'ничего не найдено' }).waitFor();
    // a direct link: the confirmation comes first; "Нет" leads home
    await page.goto(`${SITE}/drama/?id=${adultId}`);
    await page.getByRole('button', { name: 'Нет' }).click();
    await page.waitForURL(`${SITE}/`);
    await page.goto(`${SITE}/drama/?id=${adultId}`);
    await page.getByRole('button', { name: 'Мне исполнилось 18 лет' }).click();
    await page.locator('.drama-info h1').waitFor();
    assert.equal(await page.locator('.drama-info .age-mark').textContent(), '18+');
    // confirmed once: the series is listed in the catalog too
    await page.goto(`${SITE}/catalog/`);
    await page.locator(`#grid .dcard[href*="${adultId}"]`).waitFor();
    // and search asks the server for 18+ titles as well
    await page.goto(adultSearch);
    await page.locator(`#results .dcard[href*="${adultId}"]`).waitFor();
  });

  await step('VIP page shows passes in rubles', async () => {
    await page.goto(`${SITE}/vip/`);
    await page.locator('#plans .plan').first().waitFor();
    for (const p of await page.locator('#plans .plan-price').allTextContents()) assert.match(p, /₽/);
  });

  await step('help, legal pages and the app copies render; a missing /doc/ page stays in /doc/', async () => {
    for (const [url, name] of [['/support/', '02-support'], ['/terms/', '03-terms'], ['/doc/privacy/', '04-doc-privacy'], ['/doc/', '04-doc-index']]) {
      const res = await page.goto(`${SITE}${url}`);
      assert.equal(res.status(), 200, url);
      await shot(page, name);
    }
    const missing = await page.goto(`${SITE}/doc/no-such-page/`);
    assert.equal(missing.status(), 404);
    assert.equal(await page.locator('a[href="/vip/"], a[href="/login/"], a[href="/account/"]').count(), 0);
  });

  await step('VIP page asks to log in first, keeping the chosen plan', async () => {
    await page.goto(`${SITE}/vip/?plan=vip_week`);
    await page.locator('#pay-btn:not([disabled])').waitFor();
    assert.equal(await page.locator('input[value="vip_week"]').isChecked(), true);
    assert.equal(await page.locator('#pay-btn').textContent(), 'Войти и оплатить');
    await shot(page, '05-vip-guest');
    await page.click('#pay-btn');
    await page.waitForURL(/\/login\/\?next=/);
    assert.equal(new URL(page.url()).searchParams.get('next'), '/vip/?plan=vip_week');
  });

  await step('login refuses a wrong address and a missing consent', async () => {
    await page.fill('#email', 'not-an-email');
    await page.check('#consent');
    await page.click('#send-btn');
    await page.locator('#email-error:not([hidden])').waitFor();
    await page.fill('#email', `  ${email.toUpperCase()} `);
    await page.uncheck('#consent');
    await page.click('#send-btn');
    assert.match(await page.locator('#email-error').textContent(), /согласие/);
    assert.equal(await page.locator('#step-code').isHidden(), true);
    await shot(page, '06-login');
  });

  await step('new address: code by e-mail, wrong code refused, right code signs in and returns to the plan', async () => {
    const sentAfter = new Date(Date.now() - 1000);
    await page.check('#consent');
    await page.click('#send-btn');
    await page.locator('#step-code:not([hidden])').waitFor();
    assert.equal(await page.locator('#email-display').textContent(), email); // trimmed, lower case
    const code = await emailCode(email, sentAfter);
    await shot(page, '07-code');
    await page.fill('#code', code === '0'.repeat(OTP_LENGTH) ? '1'.repeat(OTP_LENGTH) : '0'.repeat(OTP_LENGTH));
    await page.locator('#code-error:not([hidden])').waitFor();
    await page.fill('#code', code);
    await page.waitForURL(/\/vip\/\?plan=vip_week/);
    await page.locator('#pay-btn:not([disabled])').waitFor();
    assert.match(await page.locator('#pay-btn').textContent(), /^Оплатить .*₽$/);
    assert.match(await page.locator('#receipt-note').textContent(), new RegExp(email.replace(/[.]/g, '\\.')));
  });

  await step('buy VIP (local auto-confirm) -> success page shows the new end date', async () => {
    await page.click('#pay-btn');
    await page.waitForURL(/\/pay\/success\/\?order=/);
    await page.getByRole('heading', { name: 'Оплата прошла' }).waitFor({ timeout: 20000 });
    const text = await page.locator('#status').textContent();
    assert.match(text, /ВИП-доступ действует до \d+ [а-я]+ \d{4}\./);
    assert.match(text, /Кассовый чек отправлен/);
    assert.match(text, /Номер заказа: [0-9a-f-]{36}/);
    assert.doesNotMatch(text, /г\.\./);
    await shot(page, '08-pay-success');
  });

  await step('profile shows e-mail, active VIP and the paid order', async () => {
    await page.goto(`${SITE}/account/`);
    await page.locator('#account:not([hidden])').waitFor();
    assert.equal(await page.locator('#email').textContent(), email);
    assert.match(await page.locator('#vip-state').textContent(), /Действует до/);
    await page.locator('#orders .order-status.paid').first().waitFor();
    assert.equal(await page.locator('[data-account-link]').textContent(), 'Профиль');
    await shot(page, '09-account');
  });

  await step('server agrees: VIP in get_my_wallet; consent and offer acceptance in the consent log', async () => {
    const cfg = await page.evaluate(() => window.SITE_CONFIG);
    const { wallet, consents } = await page.evaluate(async (c) => {
      const client = window.supabase.createClient(c.SUPABASE_URL, c.SUPABASE_ANON_KEY);
      return { wallet: (await client.rpc('get_my_wallet')).data, consents: (await client.rpc('get_my_consents')).data };
    }, cfg);
    assert.equal(wallet?.is_vip, true);
    const byType = Object.fromEntries((consents ?? []).map((r) => [r.consent_type, r]));
    assert.equal(byType.pd_processing?.document_version, cfg.LEGAL_VERSIONS.consent, 'pd consent logged');
    assert.equal(byType.pd_processing?.source, 'web');
    assert.equal(byType.terms?.document_version, cfg.LEGAL_VERSIONS.terms, 'offer acceptance logged');
    assert.equal(byType.marketing, undefined, 'no marketing consent without the box');
  });

  await step('profile: marketing consent can be switched on and withdrawn, each change logged', async () => {
    await page.goto(`${SITE}/account/`);
    await page.locator('#consents-card:not([hidden])').waitFor();
    assert.match(await page.locator('#pd-state').textContent(), /Согласие на обработку персональных данных дано/);
    const latest = async () => page.evaluate(async (c) => {
      const client = window.supabase.createClient(c.SUPABASE_URL, c.SUPABASE_ANON_KEY);
      return ((await client.rpc('get_my_consents')).data ?? []).find((r) => r.consent_type === 'marketing') ?? null;
    }, await page.evaluate(() => window.SITE_CONFIG));
    await page.check('#marketing-toggle');
    await page.locator('#marketing-state', { hasText: 'Подписка включена' }).waitFor();
    assert.equal((await latest())?.granted, true);
    await page.uncheck('#marketing-toggle');
    await page.locator('#marketing-state', { hasText: 'Вы отписались' }).waitFor();
    assert.equal((await latest())?.granted, false);
  });

  await step('follow a series: ♡ on the series page, then it is in «Моё» and on the home page', async () => {
    await page.goto(`${SITE}/drama/?id=${dramaId}`);
    const follow = page.locator('button.follow');
    await follow.waitFor();
    assert.equal(await follow.getAttribute('aria-pressed'), 'false');
    await follow.click();
    await page.locator('button.follow[aria-pressed="true"]').waitFor();
    await page.goto(`${SITE}/my/`);
    await page.locator('#list-grid .dcard').first().waitFor();
    assert.equal(await page.locator('.tabs a[aria-current="page"]').textContent(), 'Моё');
    await page.goto(`${SITE}/`);
    await page.locator('#rows .row h2', { hasText: 'Мой список' }).waitFor();
  });

  await step('with VIP, the locked episode plays', async () => {
    await page.goto(`${SITE}/watch/?id=${dramaId}&ep=${lockedEp}`);
    await page.locator('.episodes a').first().waitFor();
    assert.equal(await page.locator('#lock').isHidden(), true);
    assert.equal(await page.locator('.episodes a.is-locked').count(), 0);
    await page.evaluate(() => { const v = document.querySelector('#video'); v.muted = true; return v.play().catch(() => {}); });
    await waitPlaying(page);
    // pausing saves the position: the series shows up in "Продолжить просмотр" at this episode
    await page.evaluate(() => document.querySelector('#video').pause());
    await sleep(1000);
    await page.goto(`${SITE}/my/`);
    await page.locator('#continue-grid .dcard-note', { hasText: `Серия ${lockedEp}` }).waitFor();
  });

  await step('a payment page for an order id that is not ours shows "not found"', async () => {
    await page.goto(`${SITE}/pay/success/?order=00000000-0000-4000-8000-000000000000`);
    await page.getByRole('heading', { name: 'Платёж не найден' }).waitFor({ timeout: 15000 });
    await page.goto(`${SITE}/pay/success/?order=<img src=x>`);
    await page.getByRole('heading', { name: 'Платёж не найден' }).waitFor();
    assert.doesNotMatch(await page.locator('main').innerText(), /\bnull\b|undefined/);
  });

  await step('signed in, a foreign "next" (also the /.//host trick) never leaves the site', async () => {
    for (const next of ['//evil.example/x', '/.//evil.example/x', '/%2e//evil.example/x', 'https://evil.example/']) {
      await page.goto(`${SITE}/login/?next=${encodeURIComponent(next)}`);
      await page.waitForURL(`${SITE}/account/`);
    }
  });

  await step('sign out, then sign in again with the same address (existing account, VIP kept)', async () => {
    await page.locator('#account:not([hidden])').waitFor();
    await page.click('#signout');
    await page.waitForURL(`${SITE}/`);
    await page.locator('[data-account-link]', { hasText: 'Войти' }).waitFor();
    await page.goto(`${SITE}/login/?next=${encodeURIComponent('/.//evil.example/steal')}`);
    const sentAfter = new Date();
    await page.fill('#email', email);
    await page.check('#consent');
    await page.click('#send-btn');
    await page.locator('#step-code:not([hidden])').waitFor();
    await page.fill('#code', await emailCode(email, sentAfter));
    await page.waitForURL(`${SITE}/account/`);
    await page.locator('#account:not([hidden])').waitFor();
    assert.match(await page.locator('#vip-state').textContent(), /Действует до/);
  });

  await step('delete account (with confirmation); the dead session is dropped instead of looping', async () => {
    const stale = await page.evaluate(() => JSON.stringify(Object.entries(localStorage)));
    await page.click('#delete-open');
    assert.equal(await page.locator('#delete-submit').isDisabled(), true);
    assert.match(await page.locator('#delete-vip').textContent(), /ВИП-доступ/);
    await shot(page, '10-delete-dialog');
    await page.check('#delete-confirm');
    await page.click('#delete-submit');
    await page.locator('#deleted:not([hidden])').waitFor();
    await page.goto(`${SITE}/account/`);
    await page.waitForURL(/\/login\/\?next=%2Faccount%2F/);

    // a browser that still holds the deleted account's session (e.g. deleted from the app):
    // paying must send it to a working login page, not bounce between /vip/ and /login/
    await page.evaluate((entries) => {
      for (const [k, v] of JSON.parse(entries)) localStorage.setItem(k, v);
    }, stale);
    await page.goto(`${SITE}/vip/?plan=vip_week`);
    await page.locator('#pay-btn:not([disabled])').waitFor();
    await page.click('#pay-btn');
    await page.waitForURL(/\/login\/\?next=/);
    await page.locator('#step-email').waitFor();
    await sleep(1000);
    assert.match(page.url(), /\/login\//, 'stays on the login page');
  });

  await step('no script errors or CSP violations on any page', async () => {
    assert.deepEqual(problems, []);
  });
} finally {
  await browser.close();
}

console.log(`\n${passed} checks passed (test address ${email})`);
