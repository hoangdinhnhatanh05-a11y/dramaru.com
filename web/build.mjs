// Builds the Russian website into web/dist: plain HTML, CSS and ES modules, nothing loaded from
// foreign CDNs at runtime (supabase-js is copied from node_modules).
//
//   node build.mjs                            web/config.json, or the local Supabase stack if it is missing
//   node build.mjs --payment-demo              local Supabase with a T-Bank DEMO terminal
//   node build.mjs --config config.prod.json  another config file
//   node build.mjs --release                  refuse legal drafts, empty seller details, a non-https API
//
// The legal documents and the help page also exist under /doc/...: the same text with no navigation
// and no links to the purchase pages. The iOS app (reader mode, App Store rules) links only there.

import { createHash } from 'node:crypto';
import { execSync } from 'node:child_process';
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import MarkdownIt from 'markdown-it';
import {
  breadcrumbJsonLd, buildRobotsTxt, buildSeoData, buildSitemapXml, catalogJsonLd,
  dramaJsonLd, dramaSeoMeta, faqJsonLd, fetchSeoCatalog, genreSeoMeta, homeJsonLd,
  jsonLdScript, renderCatalogPrerender, renderDramaPrerender, renderHomePrerender,
} from './seo.mjs';

const WEB = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(WEB, '..');
const SRC = path.join(WEB, 'src');
const LEGAL_DIR = path.join(ROOT, 'docs', 'legal', 'ru');

const args = process.argv.slice(2);
const release = args.includes('--release');
const paymentDemo = args.includes('--payment-demo');
const noCatalog = args.includes('--no-catalog');
const argVal = (flag) => (args.includes(flag) ? args[args.indexOf(flag) + 1] : null);
const configArg = argVal('--config');
const catalogApiArg = argVal('--catalog-api');
const outArg = argVal('--out');
const DIST = outArg ? path.resolve(WEB, outArg) : path.join(WEB, 'dist');

// paths match the links written in docs/legal/ru/*.md (https://домен/privacy ...)
const LEGAL = [
  { slug: 'terms', file: 'terms-offer.md', short: 'Пользовательское соглашение' },
  { slug: 'privacy', file: 'privacy-policy.md', short: 'Политика обработки персональных данных' },
  { slug: 'consent', file: 'consent.md', short: 'Согласие на обработку персональных данных' },
  { slug: 'recommendations', file: 'recommendation-rules.md', short: 'Правила рекомендательных технологий' },
  { slug: 'age-rating', file: 'age-rating.md', short: 'Возрастная маркировка' },
];

const PAGES = [
  {
    src: 'index.html', out: '', script: 'home', fullTitle: '{{APP_NAME}} — короткие вертикальные сериалы смотреть онлайн',
    description: 'Смотрите короткие вертикальные мини-сериалы на русском языке онлайн на DramaRU: новинки, топ-10, романтика, драма и фэнтези — первые серии бесплатно.',
  },
  {
    src: 'catalog.html', out: 'catalog', title: 'Каталог коротких сериалов по жанрам', script: 'catalog',
    description: 'Все короткие вертикальные сериалы DramaRU по жанрам: романтика, месть, тайная личность, фэнтези и драма. Смотрите первые серии онлайн бесплатно.',
  },
  { src: 'drama.html', out: 'drama', title: 'Сериал', script: 'drama', noindex: true, follow: true },
  { src: 'watch.html', out: 'watch', title: 'Смотреть', script: 'watch', video: true, noindex: true, follow: true },
  { src: 'search.html', out: 'search', title: 'Поиск', script: 'search', noindex: true },
  { src: 'my.html', out: 'my', title: 'Моё', script: 'my', noindex: true },
  {
    src: 'vip.html', out: 'vip', title: 'ВИП-доступ ко всем сериалам', script: 'vip',
    description: 'ВИП-доступ ко всем сериям коротких сериалов DramaRU: разовая оплата без автопродления и скрытых списаний.',
  },
  { src: 'login.html', out: 'login', title: 'Вход', script: 'login', noindex: true },
  { src: 'account.html', out: 'account', title: 'Профиль', script: 'account', noindex: true },
  { src: 'admin.html', out: 'admin', title: 'Админ-панель', script: 'admin', noindex: true },
  { src: 'pay.html', out: 'pay/success', title: 'Оплата', script: 'pay', noindex: true, body: { 'data-pay-mode': 'success' } },
  { src: 'pay.html', out: 'pay/fail', title: 'Оплата', script: 'pay', noindex: true, body: { 'data-pay-mode': 'fail' } },
  {
    src: 'support.html', out: 'support', title: 'Помощь и ответы на вопросы', script: 'nav',
    description: 'Ответы на частые вопросы о DramaRU: вход без пароля, ВИП-доступ, возврат, удаление аккаунта и контакты поддержки.',
  },
  { src: '404.html', out: '404.html', title: 'Страница не найдена', script: 'nav', noindex: true },
];

// ------------------------------------------------------------------ config

function localStackConfig() {
  // no config file: point at the local Supabase stack started with `npm run start` in backend/
  let env;
  try {
    env = execSync('npx supabase status -o env', {
      cwd: path.join(ROOT, 'backend'), encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'],
    });
  } catch {
    throw new Error('No web/config.json and the local Supabase stack is not running (cd backend && npm run start).');
  }
  const get = (key) => env.match(new RegExp(`^${key}="?([^"\\n]*)"?$`, 'm'))?.[1];
  return {
    SITE_URL: '',
    SUPABASE_URL: get('API_URL'),
    SUPABASE_ANON_KEY: get('PUBLISHABLE_KEY') || get('ANON_KEY'),
    CHECKOUT_ENABLED: true,
    // public test streams used by backend/supabase/seed.sql
    // plus the real video CDN (docs/video-pipeline.md), for episodes that already have video_path
    VIDEO_ORIGINS: ['https://devstreaming-cdn.apple.com', 'https://test-streams.mux.dev', 'https://video.dramaru.com'],
    // where /admin/ uploads videos straight from the browser: Object Storage in production,
    // a local S3-compatible server (MinIO, http) when testing
    UPLOAD_ORIGINS: ['http://127.0.0.1:9000', 'https://storage.yandexcloud.net'],
  };
}

function loadConfig() {
  const defaults = JSON.parse(readFileSync(path.join(WEB, 'config.example.json'), 'utf8'));
  if (paymentDemo) {
    if (args.includes('--config') || release) throw new Error('--payment-demo requires the local Supabase stack.');
    const local = localStackConfig();
    if (local.SUPABASE_URL !== 'http://127.0.0.1:54321') throw new Error('Unexpected local Supabase URL.');
    console.log('config: local Supabase stack (T-Bank DEMO checkout only)');
    return { ...defaults, ...local, CHECKOUT_DEMO_ONLY: true };
  }
  const file = path.resolve(WEB, configArg ?? 'config.json');
  if (existsSync(file)) {
    console.log(`config: ${path.relative(WEB, file)}`);
    return { ...defaults, ...JSON.parse(readFileSync(file, 'utf8')) };
  }
  if (configArg || release) throw new Error(`Config file not found: ${file}`);
  console.log('config: local Supabase stack (no web/config.json)');
  return { ...defaults, ...localStackConfig() };
}

function isSecretKey(key = '') {
  if (key.startsWith('sb_secret_')) return true;
  const [, payload] = key.split('.');
  if (!payload) return false;
  try {
    return JSON.parse(Buffer.from(payload, 'base64url').toString('utf8')).role !== 'anon';
  } catch {
    return false;
  }
}

function checkConfig(c) {
  const problems = [];
  if (!c.SUPABASE_URL || !c.SUPABASE_ANON_KEY || c.SUPABASE_ANON_KEY.startsWith('<')) {
    problems.push('SUPABASE_URL and SUPABASE_ANON_KEY are required');
  }
  // everything in the config is published to every visitor: only the public key may be here
  if (isSecretKey(c.SUPABASE_ANON_KEY)) {
    problems.push('SUPABASE_ANON_KEY is a SECRET key (service_role / sb_secret_): use the anon / publishable key');
  }
  if (c.SITE_URL && !/^https?:\/\/[^/]+$/.test(c.SITE_URL)) problems.push('SITE_URL must be an origin without a path, e.g. https://example.ru');
  // video hosts go into the Content-Security-Policy: exact https origins only, never a wildcard
  if (!Array.isArray(c.VIDEO_ORIGINS) || c.VIDEO_ORIGINS.some((o) => !/^https:\/\/[a-z0-9.-]+(:\d+)?$/.test(o))) {
    problems.push('VIDEO_ORIGINS must be a list of https origins, e.g. ["https://video.example.ru"]');
  }
  if (c.UPLOAD_ORIGINS === undefined) c.UPLOAD_ORIGINS = [];
  // release builds only allow https (the Object Storage endpoint); local builds also allow a
  // local S3-compatible server (MinIO) for testing /admin/ uploads
  const uploadOrigin = release
    ? /^https:\/\/[a-z0-9.-]+(:\d+)?$/
    : /^https:\/\/[a-z0-9.-]+(:\d+)?$|^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/;
  if (!Array.isArray(c.UPLOAD_ORIGINS) || c.UPLOAD_ORIGINS.some((o) => !uploadOrigin.test(o))) {
    problems.push('UPLOAD_ORIGINS must be a list of origins, e.g. ["https://storage.yandexcloud.net"]');
  }
  if (release && (!c.UPLOAD_ORIGINS.length || c.UPLOAD_ORIGINS.some((o) => !o.startsWith('https://')))) {
    problems.push('UPLOAD_ORIGINS is not set (the Object Storage endpoint for /admin/ uploads)');
  }
  if (release) {
    if (!c.SUPABASE_URL.startsWith('https://')) problems.push('SUPABASE_URL must use https://');
    if (!c.SITE_URL.startsWith('https://') || c.SITE_URL.includes('example.ru')) problems.push('SITE_URL is not set');
    if (!c.VIDEO_ORIGINS?.length || c.VIDEO_ORIGINS.some((o) => o.includes('example.ru'))) problems.push('VIDEO_ORIGINS is not set (the CDN domain of the videos)');
    for (const key of ['SELLER_NAME', 'SELLER_INN', 'SELLER_OGRNIP', 'SELLER_REG_AUTHORITY', 'SELLER_ADDRESS', 'SUPPORT_EMAIL', 'SUPPORT_PHONE']) {
      if (!c[key] || /example\.ru|Фамилия Имя/.test(c[key])) problems.push(`${key} is not set`);
    }
  }
  if (problems.length) throw new Error(`Config:\n  - ${problems.join('\n  - ')}`);
  if (c.WEB_PUSH_ENABLED === true && !/^[A-Za-z0-9_-]{87}$/.test(c.WEB_PUSH_PUBLIC_KEY ?? '')) {
    throw new Error('WEB_PUSH_PUBLIC_KEY must contain the public VAPID key when browser notifications are enabled');
  }
  if (c.INDEXNOW_KEY && !/^[a-zA-Z0-9-]{8,128}$/.test(c.INDEXNOW_KEY)) {
    throw new Error('INDEXNOW_KEY must be 8–128 alphanumeric or hyphen characters');
  }
}

// ------------------------------------------------------------------ templates

const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (ch) => (
  { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));

// {{KEY}} is escaped, {{{KEY}}} is inserted as HTML; an unknown key is a build error
function fill(template, vars, where) {
  return template.replace(/\{\{\{([A-Z0-9_]+)\}\}\}|\{\{([A-Z0-9_]+)\}\}/g, (_, raw, key) => {
    const name = raw ?? key;
    if (!(name in vars)) throw new Error(`${where}: unknown {{${name}}}`);
    return raw ? String(vars[name]) : esc(vars[name]);
  });
}

const read = (...p) => readFileSync(path.join(SRC, ...p), 'utf8');

function write(rel, content) {
  const file = path.join(DIST, rel);
  mkdirSync(path.dirname(file), { recursive: true });
  writeFileSync(file, content);
}

// "vip" -> "vip/index.html", "404.html" stays
const outFile = (out) => (out.endsWith('.html') ? out : path.posix.join(out, 'index.html'));

// ------------------------------------------------------------------ legal documents

const md = new MarkdownIt({ html: false, linkify: false, typographer: false });
const DRAFT = /ЧЕРНОВИК|\[ЗАПОЛНИТЬ|\[ПРОВЕРИТЬ ЮРИСТУ/;

// fills only fields that are pure data from the config; everything else stays for the owner and lawyer
function fillLegal(text, c, docPrefix) {
  const host = c.SITE_URL ? new URL(c.SITE_URL).host : '';
  const set = (from, value) => {
    if (value) text = text.replaceAll(from, value);
  };
  set('[ЗАПОЛНИТЬ: название приложения]', c.APP_NAME);
  set('[ЗАПОЛНИТЬ: домен сайта]', host);
  set('[ЗАПОЛНИТЬ: ИНН]', c.SELLER_INN);
  set('[ЗАПОЛНИТЬ: ОГРНИП]', c.SELLER_OGRNIP);
  for (const doc of LEGAL) {
    const href = `${docPrefix}/${doc.slug}/`;
    text = text.replaceAll(`[ЗАПОЛНИТЬ: https://домен/${doc.slug}]`, `[${c.SITE_URL}/${doc.slug}/](${href})`);
  }
  return text;
}

function renderLegal(doc, c, docPrefix) {
  const source = readFileSync(path.join(LEGAL_DIR, doc.file), 'utf8');
  const text = fillLegal(source, c, docPrefix);
  const title = text.match(/^# (.+)$/m)?.[1].trim() ?? doc.short;
  return { title, html: md.render(text), draft: DRAFT.test(text), version: hash(source).slice(0, 12), sha256: hash(source), source };
}

// ------------------------------------------------------------------ helpers

const hash = (s) => createHash('sha256').update(s).digest('hex');

function listFiles(dir) {
  return readdirSync(dir).flatMap((name) => {
    const p = path.join(dir, name);
    return statSync(p).isDirectory() ? listFiles(p) : [p];
  });
}

function sellerLines(c) {
  const mail = c.SUPPORT_EMAIL ? `<a href="mailto:${esc(c.SUPPORT_EMAIL)}">${esc(c.SUPPORT_EMAIL)}</a>` : '';
  // ЗоЗПП art. 9 (registration and the registering body), ПП 657 p. 22, 149-FZ art. 10 p. 2
  // (an address for notices under art. 15.7), T-Bank's acquiring checklist (phone, hours)
  const phone = c.SUPPORT_PHONE
    ? `<a href="tel:${esc(c.SUPPORT_PHONE.replace(/[^+\d]/g, ''))}">${esc(c.SUPPORT_PHONE)}</a>`
    : '';
  return [
    c.SELLER_NAME ? esc(c.SELLER_NAME) : '',
    [c.SELLER_INN ? `ИНН ${esc(c.SELLER_INN)}` : '', c.SELLER_OGRNIP ? `ОГРНИП ${esc(c.SELLER_OGRNIP)}` : ''].filter(Boolean).join(' · '),
    c.SELLER_REG_AUTHORITY ? `Зарегистрирован: ${esc(c.SELLER_REG_AUTHORITY)}` : '',
    c.SELLER_ADDRESS ? `Адрес: ${esc(c.SELLER_ADDRESS)}` : '',
    [phone ? `Телефон: ${phone}` : '', c.SUPPORT_HOURS ? esc(c.SUPPORT_HOURS) : ''].filter(Boolean).join(' · '),
    mail ? `Электронная почта для обращений, претензий и заявлений правообладателей: ${mail}` : '',
  ].filter(Boolean).map((line) => `<p>${line}</p>`).join('\n');
}

function appLinks(c) {
  const links = [];
  if (c.APP_STORE_URL) links.push(`<a class="btn btn-primary" href="${esc(c.APP_STORE_URL)}" rel="noopener">Скачать для iPhone</a>`);
  if (c.RUSTORE_URL) links.push(`<a class="btn btn-secondary" href="${esc(c.RUSTORE_URL)}" rel="noopener">Скачать в RuStore</a>`);
  return links.join('\n');
}

// Links allowed on /doc/ pages: other /doc/ pages, assets, anchors, e-mail, and other websites (laws
// cited in the documents). Anything else on this site (purchase pages, profile, home) is refused.
function appLinkProblems(html, siteUrl) {
  const siteHost = siteUrl ? new URL(siteUrl).host : null;
  return [...html.matchAll(/href="([^"]*)"/g)].map((m) => m[1]).filter((href) => {
    if (href.startsWith('#') || href.startsWith('mailto:')) return false;
    if (href.startsWith('/')) return !/^\/(doc|assets)\//.test(href);
    try {
      const url = new URL(href);
      if (url.protocol !== 'https:' && url.protocol !== 'http:') return true;
      return url.host === siteHost && !url.pathname.startsWith('/doc/');
    } catch {
      return true;
    }
  });
}

// The page talks only to this site, the Supabase API and the video CDN. hls.js fetches the playlist
// and segments (connect-src) and plays them through MediaSource (media-src blob:). /admin/ also
// PUTs video files straight to Object Storage (UPLOAD_ORIGINS).
function csp(c) {
  const api = new URL(c.SUPABASE_URL).origin;
  const video = [...c.VIDEO_ORIGINS, ...c.UPLOAD_ORIGINS].join(' ');
  return [
    "default-src 'self'", "script-src 'self'", "style-src 'self'", "img-src 'self' data: https:",
    `media-src 'self' blob: ${c.VIDEO_ORIGINS.join(' ')}`, `connect-src 'self' ${api} ${video}`, c.WEB_PUSH_ENABLED === true ? "worker-src 'self'" : "worker-src 'none'",
    "base-uri 'self'", "form-action 'self'", "object-src 'none'",
  ].join('; ');
}

// ------------------------------------------------------------------ build

async function build() {
  const c = loadConfig();
  checkConfig(c);

  const siteIndexable = Boolean(c.SITE_URL && (release || c.SEO_INDEXABLE === true));
  const catalogApi = catalogApiArg || c.SUPABASE_URL;
  let seo = buildSeoData({ dramas: [], episodes: [], channel: {}, genres: [] }, c.SITE_URL);
  if (!noCatalog && catalogApi && c.SUPABASE_ANON_KEY) {
    try {
      const catalog = await fetchSeoCatalog({ apiUrl: catalogApi, anonKey: c.SUPABASE_ANON_KEY });
      seo = buildSeoData(catalog, c.SITE_URL);
      console.log(`seo catalog: ${seo.dramas.length} dramas, ${seo.genres.length} genres (from ${catalogApi})`);
    } catch (err) {
      if (catalogApiArg) throw err;
      console.warn(`seo catalog skipped (${err.message}); building shell pages only`);
    }
  }

  rmSync(DIST, { recursive: true, force: true });
  mkdirSync(DIST, { recursive: true });

  // ---- static assets; module imports get the same ?v= as the pages, so a deploy never mixes versions
  const assetFiles = listFiles(path.join(SRC, 'assets'));
  // config.js includes document versions; refresh its cache key whenever a legal text or route map changes.
  const legalSources = LEGAL.map((doc) => readFileSync(path.join(LEGAL_DIR, doc.file), 'utf8')).join('');
  const routesJson = JSON.stringify(seo.seoRoutes);
  const version = hash(assetFiles.map((f) => readFileSync(f)).join('') + JSON.stringify(c) + legalSources + routesJson).slice(0, 10);
  for (const file of assetFiles) {
    const rel = path.relative(SRC, file);
    if (file.endsWith('.js')) {
      write(rel, readFileSync(file, 'utf8').replace(/from '(\.\/[a-z-]+\.js)'/g, `from '$1?v=${version}'`));
    } else {
      cpSync(file, path.join(DIST, rel));
    }
  }
  const faviconSrc = path.join(SRC, 'assets', 'img', 'favicon.ico');
  if (existsSync(faviconSrc)) cpSync(faviconSrc, path.join(DIST, 'favicon.ico'));
  write('assets/seo-routes.js', `window.SEO_ROUTES = Object.freeze(${routesJson});\n`);
  const vendor = (file) => readFileSync(path.join(WEB, 'node_modules', file), 'utf8').replace(/\n\/\/# sourceMappingURL=.*$/m, '');
  write('assets/vendor/supabase.js', vendor('@supabase/supabase-js/dist/umd/supabase.js'));
  // HLS (.m3u8) playback in browsers without native HLS (Chrome, Firefox). The full build: dubbed
  // episodes have one alternate audio track per language, which the light build cannot play.
  write('assets/vendor/hls.js', vendor('hls.js/dist/hls.min.js'));

  // ---- legal pages: /terms/ ... for the site, /doc/terms/ ... for the iOS app
  const drafts = [];
  const legalVersions = {};
  const legal = LEGAL.map((doc) => {
    const site = renderLegal(doc, c, '');
    const app = renderLegal(doc, c, '/doc');
    legalVersions[doc.slug] = site.version;
    if (site.draft) drafts.push(doc.file);
    return { ...doc, site, app };
  });
  if (release && drafts.length) {
    throw new Error(`Legal drafts still contain ЧЕРНОВИК / [ЗАПОЛНИТЬ / [ПРОВЕРИТЬ ЮРИСТУ: ${drafts.join(', ')}`);
  }

  const publicConfig = {
    SUPABASE_URL: c.SUPABASE_URL,
    SUPABASE_ANON_KEY: c.SUPABASE_ANON_KEY,
    APP_NAME: c.APP_NAME,
    SUPPORT_EMAIL: c.SUPPORT_EMAIL,
    AGE_MARK: c.AGE_MARK,
    SELL_COINS: Boolean(c.SELL_COINS),
    CHECKOUT_ENABLED: c.CHECKOUT_ENABLED === true,
    ...(paymentDemo ? { CHECKOUT_DEMO_ONLY: true } : {}),
    ENABLE_COIN_WALLET: c.ENABLE_COIN_WALLET === true,
    ENABLE_DAILY_REWARDS: c.ENABLE_DAILY_REWARDS === true,
    WEB_PUSH_ENABLED: c.WEB_PUSH_ENABLED === true,
    WEB_PUSH_PUBLIC_KEY: c.WEB_PUSH_ENABLED === true ? c.WEB_PUSH_PUBLIC_KEY : '',
    RESEND_SECONDS: Number(c.RESEND_SECONDS) || 60,
    OTP_LENGTH: Number(c.OTP_LENGTH) || 6,
    LEGAL_VERSIONS: legalVersions,
  };
  write('assets/config.js', `window.SITE_CONFIG = Object.freeze(${JSON.stringify(publicConfig, null, 2)});\n`);
  if (c.WEB_PUSH_ENABLED === true) {
    write('notifications-sw.js', read('notifications-sw.js'));
    write('manifest.webmanifest', JSON.stringify({name:c.APP_NAME,short_name:c.APP_NAME,start_url:'/account/',scope:'/',display:'standalone',
      background_color:'#0e0e12',theme_color:'#0e0e12',icons:[192,512].map(size => ({src:`/assets/img/icon-${size}.png`,sizes:`${size}x${size}`,type:'image/png'}))},null,2)+'\n');
  }
  // the app sends the same version to record_consent when it shows these texts (opaque strings)
  write('legal-versions.json', `${JSON.stringify(Object.fromEntries(legal.map((d) => [d.slug, {
    version: d.site.version, sha256: d.site.sha256, url: `/${d.slug}/`, app_url: `/doc/${d.slug}/`,
  }])), null, 2)}\n`);
  // Every published version is kept: the consent log stores only the version, and the operator must be
  // able to show the exact text a user agreed to (152-FZ art. 9 part 3). Commit docs/legal/archive/.
  if (release) {
    for (const d of legal) {
      const file = path.join(ROOT, 'docs', 'legal', 'archive', d.slug, `${d.site.version}.md`);
      if (!existsSync(file)) {
        mkdirSync(path.dirname(file), { recursive: true });
        writeFileSync(file, d.site.source);
        console.log(`archived ${path.relative(ROOT, file)}`);
      }
    }
  }

  const layout = read('layout.html');
  const footerLinks = (prefix) => legal.map((d) => `<li><a href="${prefix}/${d.slug}/">${esc(d.short)}</a></li>`).join('\n');
  const shared = {
    APP_NAME: c.APP_NAME,
    AGE_MARK: c.AGE_MARK,
    // "Нажимая «Получить код», вы подтверждаете, что вам исполнилось N лет": the content age mark,
    // and never under 14 (152-FZ: younger users act only through their parents)
    AGE_MIN: Math.max(14, Number.parseInt(c.AGE_MARK, 10) || 0),
    SUPPORT_EMAIL: c.SUPPORT_EMAIL,
    SUPPORT_HOURS: c.SUPPORT_HOURS,
    SUPPORT_HOURS_NOTE: c.SUPPORT_HOURS ? `Отвечаем ${c.SUPPORT_HOURS}.` : 'Мы ответим на ваше обращение по электронной почте.',
    VIP_CTA: c.CHECKOUT_ENABLED === true ? 'Подключить' : 'Подробнее',
    PAYMENT_NOTE: c.CHECKOUT_ENABLED === true ? 'Оплата банковской картой или через СБП. Приём платежей — АО «ТБанк».' : '',
    VAT_NOTE: c.VAT_NOTE,
    YEAR: new Date().getFullYear(),
    SELLER: sellerLines(c),
    V: version,
  };
  const partial = (name, vars) => fill(read('partials', name), { ...shared, ...vars }, name);
  const variants = {
    site: { HEADER: partial('header-site.html', {}), FOOTER: partial('footer-site.html', { LEGAL_LINKS: footerLinks('') }) },
    app: { HEADER: partial('header-app.html', {}), FOOTER: partial('footer-app.html', { LEGAL_LINKS: footerLinks('/doc') }) },
  };

  const defaultOgImage = c.OG_IMAGE_URL || (c.SITE_URL ? `${c.SITE_URL}/assets/img/og-cover.png` : '');

  const page = ({
    out, title, fullTitle, description, noindex, follow = false, script, video, body = {},
    content, variant = 'site', draft = false, ogType = 'website', ogImage = '', ogImageAlt = '',
    jsonLd = [],
  }) => {
    const indexed = siteIndexable && !noindex && !draft && variant === 'site';
    const canonical = c.SITE_URL && indexed ? `${c.SITE_URL}/${out ? `${out}/` : ''}` : '';
    const resolvedTitle = fullTitle
      ? fill(fullTitle, shared, out || 'title')
      : (title ? `${title} — ${c.APP_NAME}` : c.APP_NAME);
    const shareTitle = title ?? c.APP_NAME;
    const shareImage = ogImage || defaultOgImage;
    const robotsMeta = indexed ? '' : `<meta name="robots" content="${follow ? 'noindex, follow' : 'noindex, nofollow'}">`;
    const isHome = variant === 'site' && out === '';
    const head = [
      variant === 'site' ? '<link rel="icon" href="/favicon.ico" sizes="any">' : '',
      variant === 'site' && c.WEB_PUSH_ENABLED === true ? '<link rel="manifest" href="/manifest.webmanifest">' : '',
      `<meta http-equiv="Content-Security-Policy" content="${esc(csp(c))}">`,
      robotsMeta,
      canonical ? `<link rel="canonical" href="${esc(canonical)}">` : '',
      isHome && c.GOOGLE_SITE_VERIFICATION ? `<meta name="google-site-verification" content="${esc(c.GOOGLE_SITE_VERIFICATION)}">` : '',
      isHome && c.YANDEX_VERIFICATION ? `<meta name="yandex-verification" content="${esc(c.YANDEX_VERIFICATION)}">` : '',
      `<meta property="og:type" content="${esc(ogType)}">`,
      `<meta property="og:site_name" content="${esc(c.APP_NAME)}">`,
      '<meta property="og:locale" content="ru_RU">',
      canonical ? `<meta property="og:url" content="${esc(canonical)}">` : '',
      `<meta property="og:title" content="${esc(shareTitle)}">`,
      `<meta property="og:description" content="${esc(description ?? '')}">`,
      shareImage ? `<meta property="og:image" content="${esc(shareImage)}">` : '',
      shareImage && ogImageAlt ? `<meta property="og:image:alt" content="${esc(ogImageAlt)}">` : '',
      shareImage ? '<meta name="twitter:card" content="summary_large_image">' : '<meta name="twitter:card" content="summary">',
      `<meta name="twitter:title" content="${esc(shareTitle)}">`,
      description ? `<meta name="twitter:description" content="${esc(description)}">` : '',
      shareImage ? `<meta name="twitter:image" content="${esc(shareImage)}">` : '',
      ...jsonLd.filter(Boolean).map(jsonLdScript),
    ].filter(Boolean).join('\n');
    const scripts = script && variant === 'site'
      ? [
        `<script src="/assets/config.js?v=${version}"></script>`,
        `<script src="/assets/seo-routes.js?v=${version}"></script>`,
        `<script src="/assets/vendor/supabase.js?v=${version}"></script>`,
        video ? `<script src="/assets/vendor/hls.js?v=${version}"></script>` : '',
        `<script type="module" src="/assets/js/${script}.js?v=${version}"></script>`,
      ].filter(Boolean).join('\n')
      : '';
    const attrs = Object.entries(body).map(([k, v]) => ` ${k}="${esc(v)}"`).join('');
    const banner = draft
      ? '<div class="draft-banner" role="note">Черновик: документ ещё не проверен юристом и содержит незаполненные поля. Сайт с этой версией публиковать нельзя.</div>'
      : '';
    const html = fill(layout, {
      ...shared,
      ...variants[variant],
      TITLE: resolvedTitle,
      DESCRIPTION: description ?? '',
      HEAD: head,
      SCRIPTS: scripts,
      BODY_ATTRS: attrs,
      CONTENT: banner + content,
    }, out || 'index');
    if (variant === 'app') {
      // App Store reader rules: pages opened from the iOS app never link to the rest of the site
      const stray = appLinkProblems(html, c.SITE_URL);
      if (stray.length) throw new Error(`${out}: links outside /doc/: ${stray.join(', ')}`);
    }
    write(outFile(out), html);
  };

  const homeSsr = renderHomePrerender(seo);
  const catalogSsr = renderCatalogPrerender(seo);
  const pageVars = {
    ...shared,
    APP_LINKS: appLinks(c),
    HERO_SSR: homeSsr.hero,
    ROWS_SSR: homeSsr.rows,
    CATALOG_HEADING: catalogSsr.title,
    CATALOG_INTRO_SSR: catalogSsr.intro,
    CATALOG_CHIPS_SSR: catalogSsr.chips,
    CATALOG_GRID_SSR: catalogSsr.grid,
    DRAMA_CRUMB: 'Сериал',
    DRAMA_SSR: '<p class="muted">Загружаем сериал…</p>',
  };

  const supportContent = fill(read('pages', 'support.html'), pageVars, 'support.html');
  for (const p of PAGES) {
    const content = p.src === 'support.html' ? supportContent : fill(read('pages', p.src), pageVars, p.src);
    let jsonLd = [];
    if (p.out === '') {
      jsonLd = homeJsonLd(c.SITE_URL, c.APP_NAME, c.SUPPORT_EMAIL, defaultOgImage, seo);
    } else if (p.out === 'catalog') {
      jsonLd = catalogJsonLd(c.SITE_URL, c.APP_NAME, {
        title: p.title,
        description: p.description,
        path: '/catalog/',
        items: seo.dramas,
        breadcrumbs: [{ name: 'Главная', path: '/' }, { name: 'Жанры', path: '/catalog/' }],
      });
    } else if (p.out === 'vip') {
      jsonLd = [breadcrumbJsonLd(c.SITE_URL, [{ name: 'Главная', path: '/' }, { name: 'ВИП-доступ', path: '/vip/' }])];
    } else if (p.out === 'support') {
      jsonLd = [
        faqJsonLd(content),
        breadcrumbJsonLd(c.SITE_URL, [{ name: 'Главная', path: '/' }, { name: 'Помощь', path: '/support/' }]),
      ];
    }
    page({ ...p, content, jsonLd, ogImageAlt: `${c.APP_NAME} — короткие вертикальные сериалы` });
  }

  // ---- SSG genre landing pages (/zhanry/<slug>/)
  const catalogTpl = read('pages', 'catalog.html');
  for (const genre of seo.genres) {
    const gSsr = renderCatalogPrerender(seo, { genre });
    const gMeta = genreSeoMeta(genre);
    const content = fill(catalogTpl, {
      ...pageVars,
      CATALOG_HEADING: gSsr.title,
      CATALOG_INTRO_SSR: gSsr.intro,
      CATALOG_CHIPS_SSR: gSsr.chips,
      CATALOG_GRID_SSR: gSsr.grid,
    }, `zhanry/${genre.slug}`);
    page({
      out: `zhanry/${genre.slug}`,
      title: gMeta.title,
      description: gMeta.description,
      script: 'catalog',
      body: { 'data-genre-tag': genre.tag },
      content,
      ogImage: genre.items[0]?.cover || defaultOgImage,
      ogImageAlt: `Сериалы в жанре «${genre.tag}»`,
      jsonLd: catalogJsonLd(c.SITE_URL, c.APP_NAME, {
        title: gMeta.title,
        description: gMeta.description,
        path: genre.path,
        items: genre.items,
        breadcrumbs: [
          { name: 'Главная', path: '/' },
          { name: 'Жанры', path: '/catalog/' },
          { name: genre.tag, path: genre.path },
        ],
      }),
    });
  }

  // ---- SSG individual drama pages (/serial/<slug>/)
  const dramaTpl = read('pages', 'drama.html');
  for (const drama of seo.dramas) {
    const dMeta = dramaSeoMeta(drama);
    const content = fill(dramaTpl, {
      ...pageVars,
      DRAMA_CRUMB: drama.title,
      DRAMA_SSR: renderDramaPrerender(drama, seo, { enableCoins: c.ENABLE_COIN_WALLET === true }),
    }, `serial/${drama.slug}`);
    page({
      out: `serial/${drama.slug}`,
      title: dMeta.title,
      description: dMeta.description,
      script: 'drama',
      body: { 'data-drama-id': drama.id },
      content,
      ogType: 'video.tv_show',
      ogImage: drama.cover || defaultOgImage,
      ogImageAlt: `Постер сериала «${drama.title}»`,
      jsonLd: dramaJsonLd(c.SITE_URL, c.APP_NAME, drama, seo),
    });
  }

  for (const d of legal) {
    for (const [variant, out, r] of [['site', d.slug, d.site], ['app', `doc/${d.slug}`, d.app]]) {
      page({
        out,
        title: r.title,
        description: d.short,
        script: 'nav',
        variant,
        draft: r.draft,
        content: `<article class="page legal"><div class="wrap prose">${r.html}</div></article>`,
      });
    }
  }

  // help page for the App Store "Support URL" and the iOS app: without the purchase questions
  const legalLink = new RegExp(`href="/(${LEGAL.map((d) => d.slug).join('|')})/"`, 'g');
  const support = supportContent
    .replace(/<!-- web-only -->[\s\S]*?<!-- \/web-only -->/g, '')
    .replace(legalLink, 'href="/doc/$1/"');
  page({ out: 'doc/support', title: 'Помощь', description: 'Помощь', variant: 'app', content: support });

  // /doc/ itself and any missing /doc/... address (Caddy's handle_errors) stay inside the app copy
  const docList = [...legal.map((d) => [`/doc/${d.slug}/`, d.short]), ['/doc/support/', 'Помощь']]
    .map(([href, text]) => `<li><a href="${href}">${esc(text)}</a></li>`).join('\n');
  page({
    out: 'doc', title: 'Документы', variant: 'app',
    content: `<section class="page"><div class="wrap narrow"><h1>Документы</h1><ul class="doc-list">\n${docList}\n</ul></div></section>`,
  });
  page({
    out: 'doc/404.html', title: 'Страница не найдена', variant: 'app',
    content: '<section class="page"><div class="wrap narrow status"><h1>Страница не найдена</h1>'
      + '<p class="lead">Возможно, ссылка устарела.</p><div class="actions"><a class="btn btn-secondary" href="/doc/">Документы</a></div></div></section>',
  });

  write('robots.txt', buildRobotsTxt({ siteUrl: c.SITE_URL, indexable: siteIndexable }));
  if (siteIndexable && c.INDEXNOW_KEY) {
    write(`${c.INDEXNOW_KEY}.txt`, `${c.INDEXNOW_KEY}\n`);
  }
  if (siteIndexable && c.SITE_URL) {
    const staticSitemap = [
      { slug: '', changefreq: 'daily', priority: '1.0' },
      { slug: 'catalog', changefreq: 'daily', priority: '0.9' },
      { slug: 'vip', changefreq: 'weekly', priority: '0.6' },
      { slug: 'support', changefreq: 'monthly', priority: '0.5' },
      ...legal.filter((d) => !d.site.draft).map((d) => ({ slug: d.slug, changefreq: 'monthly', priority: '0.3' })),
    ];
    const xml = buildSitemapXml({ siteUrl: c.SITE_URL, staticPages: staticSitemap, genres: seo.genres, dramas: seo.dramas });
    write('sitemap.xml', xml);
    const urls = [
      ...staticSitemap.map((p) => `${c.SITE_URL}/${p.slug ? `${p.slug}/` : ''}`),
      ...seo.genres.map((g) => g.url),
      ...seo.dramas.map((d) => d.url),
    ];
    write('seo-manifest.json', `${JSON.stringify({
      generated_at: new Date().toISOString(),
      indexable: true,
      dramas: seo.dramas.length,
      genres: seo.genres.length,
      hash: hash(urls.join('\n')).slice(0, 16),
      urls,
    }, null, 2)}\n`);
  }

  // last guard: nothing that looks like a server secret may end up in the published files
  const leaks = listFiles(DIST)
    .filter((f) => !f.includes(`${path.sep}vendor${path.sep}`) && !f.endsWith('.png') && !f.endsWith('.ico'))
    .filter((f) => /sb_secret_|service_role|TKASSA_PASSWORD|SMTP_PASS|SEND_SMS_HOOK|PRIVATE KEY|WEB_PUSH_PRIVATE_KEY/.test(readFileSync(f, 'utf8')));
  if (leaks.length) throw new Error(`Possible secret in output: ${leaks.map((f) => path.relative(DIST, f)).join(', ')}`);

  console.log(`built ${path.relative(ROOT, DIST)} (v=${version}, api ${c.SUPABASE_URL}, indexable=${siteIndexable}, dramas=${seo.dramas.length}, genres=${seo.genres.length})`);
  if (drafts.length) console.warn(`warning: legal drafts are not final yet: ${drafts.join(', ')}`);
}

build().catch((e) => {
  console.error(`build failed: ${e.message}`);
  process.exit(1);
});
