// Static SEO & pre-rendering helpers for build.mjs:
// - Fetches published non-18+ dramas, episodes, channel ordering, and genres from Supabase REST.
// - Generates collision-free Russian transliterated slugs (/serial/<slug>/, /zhanry/<slug>/).
// - Pre-renders semantic HTML for Home, Catalog, Genre hubs, and individual Drama pages so
//   Google, Yandex, Telegram, and VK see real content immediately without waiting for JS.
// - Emits safe JSON-LD structured data (WebSite, Organization, TVSeries, CollectionPage,
//   ItemList, BreadcrumbList, FAQPage), image-enriched sitemap.xml, and Yandex-tuned robots.txt.

import { assignDramaSlugs, assignGenreSlugs, pluralRu, slugifyRu, truncateMeta } from './src/assets/js/slug.js';

export const MIN_GENRE_DRAMAS = 3;

const compactRu = new Intl.NumberFormat('ru-RU', { notation: 'compact', maximumFractionDigits: 1 });
const formatViews = (n) => compactRu.format(Number(n) || 0);

export const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (ch) => (
  { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));

export const isHttpsUrl = (url) => typeof url === 'string' && /^https:\/\/[^\s"'<>]+$/i.test(url);

// Safe JSON-LD <script> serialization: escapes characters that could break out of <script>.
export function jsonLdScript(data) {
  if (!data || (Array.isArray(data) && !data.length)) return '';
  const safe = JSON.stringify(data)
    .replace(/</g, '\\u003c')
    .replace(/>/g, '\\u003e')
    .replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028')
    .replace(/\u2029/g, '\\u2029');
  return `<script type="application/ld+json">${safe}</script>`;
}

// ------------------------------------------------------------------ Supabase catalog fetch

async function restFetch(baseUrl, anonKey, path, { method = 'GET', body, range } = {}) {
  const headers = {
    apikey: anonKey,
    Authorization: `Bearer ${anonKey}`,
    Accept: 'application/json',
  };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (range) {
    headers['Range-Unit'] = 'items';
    headers.Range = range;
  }
  const res = await fetch(`${baseUrl.replace(/\/+$/, '')}${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
    signal: AbortSignal.timeout(15000),
  });
  if (!res.ok) throw new Error(`Catalog API ${path} -> HTTP ${res.status}`);
  return await res.json();
}

async function fetchAllPages(baseUrl, anonKey, path, pageSize = 1000) {
  const out = [];
  for (let offset = 0; offset < 50000; offset += pageSize) {
    const chunk = await restFetch(baseUrl, anonKey, path, {
      range: `${offset}-${offset + pageSize - 1}`,
    });
    if (!Array.isArray(chunk) || !chunk.length) break;
    out.push(...chunk);
    if (chunk.length < pageSize) break;
  }
  return out;
}

export async function fetchSeoCatalog({ apiUrl, anonKey }) {
  const dramaCols = 'id,title,description,cover_url,tags,play_count,free_episodes,episode_price,created_at,published_at,sort_order,orientation,season_group,season_number,age_rating,is_published';
  const [dramas, channel, genres] = await Promise.all([
    fetchAllPages(apiUrl, anonKey, `/rest/v1/dramas?select=${dramaCols}&is_published=eq.true&age_rating=lt.18&order=sort_order.asc,created_at.desc`),
    restFetch(apiUrl, anonKey, '/rest/v1/rpc/get_drama_channel', { method: 'POST', body: { p_include_adult: false } }).catch(() => ({})),
    restFetch(apiUrl, anonKey, '/rest/v1/rpc/get_drama_genres', { method: 'POST', body: { p_limit: 200, p_include_adult: false } }).catch(() => []),
  ]);

  // public.episodes is RLS-protected for anon; get_drama_list is the public RPC returning episode metadata.
  const episodes = [];
  const CONCURRENCY = 8;
  for (let i = 0; i < dramas.length; i += CONCURRENCY) {
    const batch = dramas.slice(i, i + CONCURRENCY);
    const lists = await Promise.all(batch.map((d) =>
      restFetch(apiUrl, anonKey, '/rest/v1/rpc/get_drama_list', { method: 'POST', body: { p_drama_id: d.id } })
        .then((rows) => (Array.isArray(rows) ? rows.map((r) => ({
          drama_id: d.id,
          episode_number: Number(r.order ?? r.episode_number) || 0,
          title: r.title ?? '',
          duration_seconds: Number(r.duration ?? r.duration_seconds) || 0,
        })) : []))
        .catch(() => [])));
    for (const rows of lists) episodes.push(...rows);
  }

  return { dramas, episodes, channel, genres };
}

// ------------------------------------------------------------------ SEO model

function normalizeTag(t) {
  return String(t ?? '').trim();
}

export function buildSeoData(catalog, siteUrl = '') {
  const origin = String(siteUrl ?? '').replace(/\/+$/, '');
  // 436-FZ: strictly exclude unpublished and 18+ dramas from static HTML, sitemap, and OG tags.
  const rawDramas = (catalog?.dramas ?? []).filter((d) =>
    d && d.id && d.title && d.is_published !== false && Number(d.age_rating ?? 16) < 18);

  const epsByDrama = new Map();
  for (const ep of catalog?.episodes ?? []) {
    if (!ep?.drama_id) continue;
    if (!epsByDrama.has(ep.drama_id)) epsByDrama.set(ep.drama_id, []);
    epsByDrama.get(ep.drama_id).push({
      order: Number(ep.episode_number) || 0,
      title: ep.title ?? '',
      duration: Number(ep.duration_seconds) || 0,
    });
  }
  for (const list of epsByDrama.values()) list.sort((a, b) => a.order - b.order);

  const dramaSlugs = assignDramaSlugs(rawDramas);
  const dramas = rawDramas.map((d) => {
    const episodes = epsByDrama.get(d.id) ?? [];
    const slug = dramaSlugs.get(d.id);
    const tags = [...new Set((d.tags ?? []).map(normalizeTag).filter(Boolean))];
    const publishedAt = d.published_at || d.created_at || null;
    return {
      id: d.id,
      slug,
      path: `/serial/${slug}/`,
      url: origin ? `${origin}/serial/${slug}/` : `/serial/${slug}/`,
      title: String(d.title).trim(),
      description: String(d.description ?? '').trim(),
      cover: isHttpsUrl(d.cover_url) ? d.cover_url : '',
      tags,
      views: Number(d.play_count) || 0,
      free: Number(d.free_episodes) || 0,
      price: Number(d.episode_price) || 0,
      ageRating: Number(d.age_rating ?? 16),
      seasonGroup: d.season_group ?? null,
      season: d.season_number ?? null,
      publishedAt,
      createdAt: d.created_at || publishedAt,
      isNew: publishedAt ? (Date.now() - new Date(publishedAt).getTime()) < 14 * 86400000 : false,
      episodes,
      episodeCount: episodes.length,
    };
  });

  const byId = new Map(dramas.map((d) => [d.id, d]));

  // Genre aggregation: count dramas per Russian tag, preserve API popularity order when available.
  const dramasByTag = new Map();
  for (const d of dramas) {
    for (const tag of d.tags) {
      if (!dramasByTag.has(tag)) dramasByTag.set(tag, []);
      dramasByTag.get(tag).push(d);
    }
  }
  const orderedTagNames = [];
  const seenTag = new Set();
  for (const g of catalog?.genres ?? []) {
    const clean = normalizeTag(g);
    if (clean && dramasByTag.has(clean) && !seenTag.has(clean)) {
      seenTag.add(clean);
      orderedTagNames.push(clean);
    }
  }
  for (const [tag] of [...dramasByTag.entries()].sort((a, b) => b[1].length - a[1].length || a[0].localeCompare(b[0], 'ru'))) {
    if (!seenTag.has(tag)) {
      seenTag.add(tag);
      orderedTagNames.push(tag);
    }
  }

  const indexableTags = orderedTagNames.filter((t) => (dramasByTag.get(t)?.length ?? 0) >= MIN_GENRE_DRAMAS);
  const genreSlugs = assignGenreSlugs(indexableTags);
  const genres = indexableTags.map((tag) => {
    const slug = genreSlugs.get(tag);
    const items = [...dramasByTag.get(tag)].sort((a, b) => b.views - a.views || String(b.publishedAt ?? '').localeCompare(String(a.publishedAt ?? '')));
    return {
      tag,
      slug,
      path: `/zhanry/${slug}/`,
      url: origin ? `${origin}/zhanry/${slug}/` : `/zhanry/${slug}/`,
      items,
      count: items.length,
    };
  });
  const genreByTag = new Map(genres.map((g) => [g.tag, g]));

  // Channel lists from RPC (fall back cleanly to sorted dramas if channel RPC was empty).
  const pickList = (arr, fallback) => {
    const list = (arr ?? []).map((m) => byId.get(m?.drama_id ?? m?.id)).filter(Boolean);
    return list.length ? list : fallback;
  };
  const byViews = [...dramas].sort((a, b) => b.views - a.views);
  const byFresh = [...dramas].sort((a, b) => String(b.publishedAt ?? '').localeCompare(String(a.publishedAt ?? '')));
  const channel = {
    banner: pickList(catalog?.channel?.loop, byViews.slice(0, 5)),
    trending: pickList(catalog?.channel?.trending, byViews.slice(0, 12)),
    top: pickList(catalog?.channel?.top, byViews.slice(0, 10)),
    fresh: pickList(catalog?.channel?.new, byFresh.slice(0, 12)),
    recommend: pickList(catalog?.channel?.recommend, byViews.slice(0, 24)),
  };

  // Related dramas heuristic matching backend _related_dramas (shared tags desc, views desc).
  const relatedOf = (drama, limit = 6) => {
    const tagSet = new Set(drama.tags.map((t) => t.toLowerCase()));
    return dramas
      .filter((other) => other.id !== drama.id && other.episodeCount > 0 && (!drama.seasonGroup || other.seasonGroup !== drama.seasonGroup))
      .map((other) => ({
        drama: other,
        shared: other.tags.reduce((acc, t) => acc + (tagSet.has(t.toLowerCase()) ? 1 : 0), 0),
      }))
      .sort((a, b) => b.shared - a.shared || b.drama.views - a.drama.views)
      .slice(0, limit)
      .map((x) => x.drama);
  };

  const seoRoutes = {
    dramas: Object.fromEntries(dramas.map((d) => [d.id, d.slug])),
    genres: Object.fromEntries(genres.map((g) => [g.tag, g.slug])),
  };

  return { dramas, byId, genres, genreByTag, allTags: orderedTagNames, channel, relatedOf, seoRoutes };
}

// ------------------------------------------------------------------ HTML pre-rendering

function renderPosterImg(d, { loading = 'lazy', eager = false, alt = '' } = {}) {
  if (!d.cover) return '<span class="poster-empty" aria-hidden="true"></span>';
  const loadAttr = eager ? 'loading="eager" fetchpriority="high"' : `loading="${loading}"`;
  return `<img src="${esc(d.cover)}" alt="${esc(alt)}" ${loadAttr} decoding="async" referrerpolicy="no-referrer">`;
}

function renderCardHtml(d, { rank = 0, eager = false } = {}) {
  const badges = [];
  if (d.isNew) badges.push('<span class="dcard-badge">Новинка</span>');
  if (d.season > 1) badges.push(`<span class="dcard-badge dcard-season">Сезон ${esc(d.season)}</span>`);
  return `<a class="dcard" href="${esc(d.path)}">`
    + `<span class="dcard-poster">`
    + renderPosterImg(d, { eager, alt: `Постер сериала «${d.title}»` })
    + (rank ? `<span class="dcard-rank" aria-label="Место ${rank}">${rank}</span>` : '')
    + (badges.length ? `<span class="dcard-badges">${badges.join('')}</span>` : '')
    + `<span class="dcard-views" aria-label="Просмотров: ${esc(formatViews(d.views))}">▶ ${esc(formatViews(d.views))}</span>`
    + `<span class="dcard-age" aria-label="Возрастная категория ${d.ageRating}+">${d.ageRating}+</span>`
    + `</span>`
    + `<span class="dcard-title">${esc(d.title)}</span>`
    + `</a>`;
}

function renderRowHtml(title, list, { more = '', ranked = false } = {}) {
  if (!list.length) return '';
  return `<section class="row"><div class="wrap">`
    + `<div class="row-head"><h2>${esc(title)}</h2>`
    + (more ? `<a class="row-more" href="${esc(more)}">Все ›</a>` : '')
    + `</div>`
    + `<div class="cards${ranked ? ' cards-ranked' : ''}">${list.map((d, i) => renderCardHtml(d, { rank: ranked ? i + 1 : 0 })).join('')}</div>`
    + `</div></section>`;
}

export function renderHomePrerender(seo) {
  if (!seo?.dramas?.length) {
    return {
      hero: '<div class="hero-slide hero-skeleton" aria-hidden="true"></div>',
      rows: '<section class="row"><div class="wrap"><div class="row-head"><h2>Новинки</h2></div><div class="cards cards-skeleton" aria-hidden="true"><span></span><span></span><span></span><span></span></div></div></section>',
    };
  }
  const featured = seo.channel.banner[0] ?? seo.dramas[0];
  const hero = `<article class="hero-slide" aria-roledescription="слайд" aria-label="1 из 1">`
    + `<div class="hero-bg" aria-hidden="true">${renderPosterImg(featured, { eager: true, alt: '' })}</div>`
    + `<div class="wrap hero-content">`
    + `<a class="hero-poster" href="${esc(featured.path)}" tabindex="-1" aria-hidden="true">${renderPosterImg(featured, { eager: true, alt: '' })}</a>`
    + `<div class="hero-text">`
    + `<h2 class="hero-title">${esc(featured.title)}</h2>`
    + (featured.description ? `<p class="hero-desc">${esc(featured.description)}</p>` : '')
    + `<div class="actions">`
    + `<a class="btn btn-primary" href="/watch/?id=${esc(encodeURIComponent(featured.id))}&amp;ep=1">▶ Смотреть</a>`
    + `<a class="btn btn-secondary" href="${esc(featured.path)}">Подробнее</a>`
    + `</div></div></div></article>`;

  const genreLinks = seo.genres.slice(0, 14).map((g) =>
    `<a class="chip" href="${esc(g.path)}">${esc(g.tag)}</a>`).join('');

  const rows = [
    renderRowHtml('Новинки', seo.channel.fresh.slice(0, 12), { more: '/catalog/?sort=new' }),
    renderRowHtml('Топ-10', seo.channel.top.slice(0, 10), { more: '/catalog/?sort=top', ranked: true }),
    renderRowHtml('Рекомендуем', seo.channel.recommend.slice(0, 12), { more: '/catalog/' }),
    genreLinks
      ? `<section class="row"><div class="wrap"><div class="row-head"><h2>Популярные жанры</h2><a class="row-more" href="/catalog/">Все ›</a></div><div class="chips">${genreLinks}</div></div></section>`
      : '',
  ].filter(Boolean).join('\n');

  return { hero, rows };
}

export function renderCatalogPrerender(seo, { genre = null } = {}) {
  if (!seo?.dramas?.length) {
    return {
      title: genre ? genre.tag : 'Жанры',
      intro: '',
      chips: '',
      grid: '<p class="muted">Загружаем сериалы…</p>',
    };
  }
  const activeTag = genre?.tag ?? '';
  const allChip = `<a class="chip${activeTag ? '' : ' is-active'}" href="/catalog/" data-tag=""${activeTag ? '' : ' aria-current="page"'}>Все</a>`;
  // Render the same list the client used to fetch (all tags, thin genres included), so the
  // page does not call get_drama_genres again just to replace these chips.
  const chips = [
    allChip,
    ...(seo.allTags ?? []).slice(0, 200).map((tag) => {
      const indexed = seo.genreByTag.get(tag);
      const href = indexed ? indexed.path : `/catalog/?tag=${encodeURIComponent(tag)}`;
      const isAct = tag === activeTag;
      return `<a class="chip${isAct ? ' is-active' : ''}" href="${esc(href)}" data-tag="${esc(tag)}"${isAct ? ' aria-current="page"' : ''}>${esc(tag)}</a>`;
    }),
  ].join('');

  const list = genre ? genre.items : seo.channel.recommend.slice(0, 24);
  const grid = list.length
    ? list.map((d, idx) => renderCardHtml(d, { eager: idx < 4 })).join('')
    : '<p class="muted">В этом жанре нет сериалов.</p>';

  const intro = genre
    ? `<p class="muted small seo-intro">Подборка коротких вертикальных сериалов в жанре «${esc(genre.tag)}» — ${genre.count} ${pluralRu(genre.count, 'сериал', 'сериала', 'сериалов')} на русском языке онлайн. Первые серии доступны бесплатно.</p>`
    : `<p class="muted small seo-intro">Все короткие вертикальные сериалы DramaRU — ${seo.dramas.length} ${pluralRu(seo.dramas.length, 'сериал', 'сериала', 'сериалов')} по жанрам, новинкам и топу.</p>`;

  return { title: genre ? `Сериалы: ${genre.tag}` : 'Жанры', intro, chips, grid };
}

export function renderDramaPrerender(drama, seo, { enableCoins = false } = {}) {
  const count = drama.episodeCount;
  const free = Math.min(drama.free, count);
  const epWord = pluralRu(count, 'серия', 'серии', 'серий');
  const firstOrder = drama.episodes[0]?.order ?? 1;
  const genreLinks = drama.tags
    .map((t) => seo.genreByTag.get(t))
    .filter(Boolean)
    .slice(0, 8)
    .map((g) => `<a class="chip" href="${esc(g.path)}">${esc(g.tag)}</a>`)
    .join('');

  const epItems = drama.episodes.map((e) => {
    const locked = e.order > drama.free;
    const lockText = enableCoins ? 'открыть за монеты или с ВИП' : 'доступна с ВИП';
    return `<li><a class="ep${locked ? ' is-locked' : ''}${locked && enableCoins ? ' has-coin-action' : ''}" `
      + `href="/watch/?id=${esc(encodeURIComponent(drama.id))}&amp;ep=${e.order}" `
      + `aria-label="Серия ${e.order}${locked ? `, ${lockText}` : ''}">${e.order}`
      + (locked ? `<span class="ep-lock" aria-label="${lockText}">🔒</span>` : '')
      + (locked && enableCoins ? '<span class="ep-action">За монеты</span>' : '')
      + `</a></li>`;
  }).join('');

  const related = seo.relatedOf(drama, 6);
  return `<div class="drama-head">`
    + `<div class="drama-poster">${renderPosterImg(drama, { eager: true, alt: `Постер сериала «${drama.title}»` })}</div>`
    + `<div class="drama-info">`
    + `<h1>${esc(drama.title)}</h1>`
    + `<p class="drama-meta">${count} ${epWord}${free ? ` · первые ${free} бесплатно` : ''} · ▶ ${esc(formatViews(drama.views))}</p>`
    + (drama.description ? `<p class="drama-desc">${esc(drama.description)}</p>` : '')
    + (genreLinks ? `<div class="chips drama-genres" aria-label="Жанры сериала">${genreLinks}</div>` : '')
    + `<div class="actions">`
    + (count ? `<a class="btn btn-primary" href="/watch/?id=${esc(encodeURIComponent(drama.id))}&amp;ep=${firstOrder}">▶ Смотреть серию ${firstOrder}</a>` : '')
    + (count > free ? '<a class="btn btn-gold" href="/vip/">Все серии с ВИП</a>' : '')
    + `</div>`
    + `<p class="hero-note"><span class="age-mark">${drama.ageRating}+</span> Возрастная категория</p>`
    + `</div></div>`
    + `<section class="drama-episodes"><h2>Серии</h2>`
    + (count ? `<ol class="episodes">${epItems}</ol>` : '<p class="muted">Нет доступных серий.</p>')
    + `</section>`
    + (related.length ? renderRowHtml('Похожие сериалы', related) : '');
}

// ------------------------------------------------------------------ JSON-LD schemas

export function breadcrumbJsonLd(siteUrl, items) {
  const origin = String(siteUrl ?? '').replace(/\/+$/, '');
  if (!origin || !items?.length) return null;
  return {
    '@context': 'https://schema.org',
    '@type': 'BreadcrumbList',
    itemListElement: items.map((item, idx) => ({
      '@type': 'ListItem',
      position: idx + 1,
      name: item.name,
      ...(item.path ? { item: `${origin}${item.path}` } : {}),
    })),
  };
}

export function homeJsonLd(siteUrl, appName, supportEmail, ogImage, seo) {
  const origin = String(siteUrl ?? '').replace(/\/+$/, '');
  if (!origin) return [];
  const schemas = [
    {
      '@context': 'https://schema.org',
      '@type': 'WebSite',
      name: appName,
      url: `${origin}/`,
      inLanguage: 'ru',
      potentialAction: {
        '@type': 'SearchAction',
        target: `${origin}/search/?q={search_term_string}`,
        'query-input': 'required name=search_term_string',
      },
    },
    {
      '@context': 'https://schema.org',
      '@type': 'Organization',
      name: appName,
      url: `${origin}/`,
      logo: `${origin}/assets/img/icon-512.png`,
      ...(ogImage ? { image: ogImage } : {}),
      ...(supportEmail ? { email: supportEmail } : {}),
    },
  ];
  const top = seo?.channel?.top?.slice(0, 10) ?? [];
  if (top.length) {
    schemas.push({
      '@context': 'https://schema.org',
      '@type': 'ItemList',
      name: `Топ коротких сериалов — ${appName}`,
      itemListElement: top.map((d, i) => ({
        '@type': 'ListItem',
        position: i + 1,
        name: d.title,
        url: d.url,
        ...(d.cover ? { image: d.cover } : {}),
      })),
    });
  }
  return schemas;
}

export function catalogJsonLd(siteUrl, appName, { title, description, path, items, breadcrumbs }) {
  const origin = String(siteUrl ?? '').replace(/\/+$/, '');
  if (!origin) return [];
  const schemas = [
    {
      '@context': 'https://schema.org',
      '@type': 'CollectionPage',
      name: `${title} — ${appName}`,
      description,
      url: `${origin}${path}`,
      inLanguage: 'ru',
      mainEntity: {
        '@type': 'ItemList',
        numberOfItems: items.length,
        itemListElement: items.slice(0, 30).map((d, i) => ({
          '@type': 'ListItem',
          position: i + 1,
          name: d.title,
          url: d.url,
          ...(d.cover ? { image: d.cover } : {}),
        })),
      },
    },
  ];
  const bc = breadcrumbJsonLd(origin, breadcrumbs);
  if (bc) schemas.push(bc);
  return schemas;
}

export function dramaJsonLd(siteUrl, appName, drama, seo) {
  const origin = String(siteUrl ?? '').replace(/\/+$/, '');
  if (!origin) return [];
  const firstOrder = drama.episodes[0]?.order ?? 1;
  const tvSeries = {
    '@context': 'https://schema.org',
    '@type': 'TVSeries',
    name: drama.title,
    url: drama.url,
    inLanguage: 'ru',
    contentRating: `${drama.ageRating}+`,
    numberOfEpisodes: drama.episodeCount,
    ...(drama.description ? { description: drama.description } : {}),
    ...(drama.cover ? { image: drama.cover } : {}),
    ...(drama.tags.length ? { genre: drama.tags.slice(0, 8) } : {}),
    ...(drama.publishedAt ? { datePublished: String(drama.publishedAt).slice(0, 10) } : {}),
    publisher: { '@type': 'Organization', name: appName, url: `${origin}/` },
    ...(drama.views > 0 ? {
      interactionStatistic: {
        '@type': 'InteractionCounter',
        interactionType: { '@type': 'WatchAction' },
        userInteractionCount: drama.views,
      },
    } : {}),
    ...(drama.episodeCount > 0 ? {
      potentialAction: {
        '@type': 'WatchAction',
        target: `${origin}/watch/?id=${encodeURIComponent(drama.id)}&ep=${firstOrder}`,
      },
    } : {}),
  };

  const primaryGenre = drama.tags.map((t) => seo.genreByTag.get(t)).find(Boolean);
  const crumbs = [
    { name: 'Главная', path: '/' },
    { name: 'Жанры', path: '/catalog/' },
    ...(primaryGenre ? [{ name: primaryGenre.tag, path: primaryGenre.path }] : []),
    { name: drama.title, path: drama.path },
  ];
  return [tvSeries, breadcrumbJsonLd(origin, crumbs)];
}

export function faqJsonLd(html) {
  const items = [];
  const strip = (s) => s.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').replace(/\s+([.,;:!?])/g, '$1').trim();
  for (const m of html.matchAll(/<details>\s*<summary>([\s\S]*?)<\/summary>([\s\S]*?)<\/details>/gi)) {
    const q = strip(m[1]);
    const a = strip(m[2]);
    if (q && a) {
      items.push({
        '@type': 'Question',
        name: q,
        acceptedAnswer: { '@type': 'Answer', text: a },
      });
    }
  }
  if (!items.length) return null;
  return { '@context': 'https://schema.org', '@type': 'FAQPage', mainEntity: items };
}

// ------------------------------------------------------------------ SEO meta copy helpers

export function dramaSeoMeta(drama) {
  const count = drama.episodeCount;
  const epWord = pluralRu(count, 'серия', 'серии', 'серий');
  const title = count > 0
    ? `«${drama.title}» — смотреть короткий сериал онлайн (${count} ${epWord})`
    : `«${drama.title}» — смотреть короткий сериал онлайн`;
  const freeNote = drama.free > 0 ? ` Первые ${Math.min(drama.free, count || drama.free)} серии бесплатно.` : '';
  const desc = drama.description
    ? truncateMeta(`${drama.description}${freeNote}`, 160)
    : truncateMeta(`Смотрите короткий сериал «${drama.title}» (${count} ${epWord}) онлайн на русском языке.${freeNote}`, 160);
  return { title, description: desc };
}

export function genreSeoMeta(genre) {
  const word = pluralRu(genre.count, 'сериал', 'сериала', 'сериалов');
  const sample = genre.items.slice(0, 3).map((d) => `«${d.title}»`).join(', ');
  return {
    title: `Короткие сериалы «${genre.tag}» — смотреть онлайн (${genre.count})`,
    description: truncateMeta(
      `Смотрите короткие вертикальные сериалы в жанре «${genre.tag}» (${genre.count} ${word}): ${sample}. Первые серии на русском языке бесплатно.`,
      160,
    ),
  };
}

// ------------------------------------------------------------------ robots.txt & sitemap.xml

export function buildRobotsTxt({ siteUrl, indexable }) {
  if (!indexable) return 'User-agent: *\nDisallow: /\n';
  const origin = String(siteUrl ?? '').replace(/\/+$/, '');
  const disallow = [
    '/admin/',
    '/account/',
    '/login/',
    '/my/',
    '/pay/',
    '/doc/',
    '/search/',
    '/watch/',
    '/drama/',
  ];
  const lines = [
    'User-agent: *',
    'Allow: /',
    ...disallow.map((p) => `Disallow: ${p}`),
    '',
    'User-agent: Yandex',
    'Allow: /',
    ...disallow.map((p) => `Disallow: ${p}`),
    'Clean-param: ep&resume&next&sort&tag&v /',
    ...(origin ? [`Host: ${origin}`] : []),
    '',
    ...(origin ? [`Sitemap: ${origin}/sitemap.xml`] : []),
  ];
  return `${lines.join('\n').trim()}\n`;
}

export function buildSitemapXml({ siteUrl, staticPages = [], genres = [], dramas = [] }) {
  const origin = String(siteUrl ?? '').replace(/\/+$/, '');
  if (!origin) return '';
  const today = new Date().toISOString().slice(0, 10);
  const xmlEsc = (s) => esc(s);
  const urlBlock = ({ loc, lastmod, changefreq, priority, image, imageTitle }) => {
    const parts = [
      '  <url>',
      `    <loc>${xmlEsc(loc)}</loc>`,
      lastmod ? `    <lastmod>${xmlEsc(lastmod)}</lastmod>` : '',
      changefreq ? `    <changefreq>${xmlEsc(changefreq)}</changefreq>` : '',
      priority ? `    <priority>${xmlEsc(priority)}</priority>` : '',
      image ? `    <image:image><image:loc>${xmlEsc(image)}</image:loc>${imageTitle ? `<image:title>${xmlEsc(imageTitle)}</image:title>` : ''}</image:image>` : '',
      '  </url>',
    ].filter(Boolean);
    return parts.join('\n');
  };

  const entries = [
    ...staticPages.map((p) => urlBlock({
      loc: `${origin}/${p.slug ? `${p.slug}/` : ''}`,
      lastmod: p.lastmod || today,
      changefreq: p.changefreq || 'weekly',
      priority: p.priority || '0.7',
    })),
    ...genres.map((g) => urlBlock({
      loc: g.url,
      lastmod: today,
      changefreq: 'daily',
      priority: '0.8',
    })),
    ...dramas.map((d) => urlBlock({
      loc: d.url,
      lastmod: d.publishedAt ? String(d.publishedAt).slice(0, 10) : today,
      changefreq: 'weekly',
      priority: '0.9',
      image: d.cover,
      imageTitle: d.title,
    })),
  ];

  return `<?xml version="1.0" encoding="UTF-8"?>\n`
    + `<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:image="http://www.google.com/schemas/sitemap-image/1.1">\n`
    + `${entries.join('\n')}\n`
    + `</urlset>\n`;
}

export { slugifyRu };
