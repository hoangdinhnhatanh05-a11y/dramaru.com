// Home: a banner carousel, then new, top and recommended series.
// Phones get a three-column "Популярное" grid instead of the banner and the Top-10 row (CSS decides).

import { $, h, initHeader, sessionUser } from './core.js';
import {
  card, catalogUrl, dramaUrl, loadChannel, loadContinue, loadDramas, loadMyList, poster, recoNote, row, watchUrl,
} from './catalog-data.js';

const PHONE_GRID = 9;
const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

function slide(d, index, total) {
  return h('article', { class: 'hero-slide', 'aria-roledescription': 'слайд', 'aria-label': `${index + 1} из ${total}` },
    h('div', { class: 'hero-bg', 'aria-hidden': 'true' }, poster(d, { loading: index ? 'lazy' : 'eager' })),
    h('div', { class: 'wrap hero-content' },
      h('a', { class: 'hero-poster', href: dramaUrl(d.id), tabindex: '-1', 'aria-hidden': 'true' }, poster(d, { loading: index ? 'lazy' : 'eager' })),
      h('div', { class: 'hero-text' },
        h('h2', { class: 'hero-title' }, d.title),
        d.description ? h('p', { class: 'hero-desc' }, d.description) : null,
        h('div', { class: 'actions' },
          h('a', { class: 'btn btn-primary', href: watchUrl(d.id) }, '▶ Смотреть'),
          h('a', { class: 'btn btn-secondary', href: dramaUrl(d.id) }, 'Подробнее')))));
}

function carousel(dramas) {
  const track = $('#hero-track');
  const dots = $('#hero-dots');
  if (!dramas.length) {
    $('#hero').hidden = true;
    return;
  }
  $('#hero').hidden = false;
  const slides = dramas.map((d, i) => slide(d, i, dramas.length));
  track.replaceChildren(...slides);
  let current = 0;
  const buttons = dramas.map((d, i) => h('button', {
    type: 'button', class: 'hero-dot', 'aria-label': `Слайд ${i + 1}: ${d.title}`, onclick: () => show(i, true),
  }));
  dots.replaceChildren(...buttons);
  dots.hidden = dramas.length < 2;

  function mark(i) {
    current = i;
    buttons.forEach((b, j) => b.setAttribute('aria-current', j === i ? 'true' : 'false'));
  }
  function show(i, byUser) {
    if (byUser) paused = true;
    track.scrollTo({ left: slides[i].offsetLeft, behavior: reduceMotion ? 'auto' : 'smooth' });
    mark(i);
  }
  // the slide in view decides the active dot (also when the user swipes)
  const seen = new IntersectionObserver((entries) => {
    for (const e of entries) if (e.isIntersecting) mark(slides.indexOf(e.target));
  }, { root: track, threshold: 0.6 });
  slides.forEach((s) => seen.observe(s));
  mark(0);

  // auto-advance, but never while the user is reading or has taken over
  let paused = reduceMotion || dramas.length < 2;
  const hero = $('#hero');
  hero.addEventListener('pointerenter', () => { paused = true; });
  hero.addEventListener('pointerleave', () => { paused = reduceMotion; });
  hero.addEventListener('focusin', () => { paused = true; });
  track.addEventListener('touchstart', () => { paused = true; }, { passive: true });
  setInterval(() => {
    if (!paused && !document.hidden) show((current + 1) % slides.length, false);
  }, 6000);
}

function popularGrid(dramas) {
  return h('section', { class: 'row phone-only', id: 'popular' }, h('div', { class: 'wrap' },
    h('div', { class: 'row-head' },
      h('h2', {}, 'Популярное'),
      h('a', { class: 'row-more', href: catalogUrl('', 'trending') }, 'Все ›')),
    h('div', { class: 'grid3' }, dramas.map((d) => card(d)))));
}

async function render() {
  const hasSsr = Boolean($('#rows').querySelector('.dcard'));
  let channel;
  try {
    channel = await loadChannel();
  } catch {
    if (hasSsr) return;
    $('#rows').replaceChildren(h('div', { class: 'wrap catalog-empty' },
      h('h2', {}, 'Не удалось загрузить сериалы'),
      h('p', { class: 'muted' }, 'Проверьте подключение к интернету и попробуйте ещё раз.'),
      h('button', { class: 'btn btn-primary', type: 'button', onclick: async (event) => { event.currentTarget.disabled = true; await render(); } }, 'Попробовать снова')));
    $('#hero').hidden = true;
    return;
  }
  const { banner, trending, top, fresh, all } = channel;
  carousel(banner.length ? banner : trending.slice(0, 5));

  let recommended = all;

  const rows = [];
  // signed in: the viewer's own rows first (shared with the app)
  if (await sessionUser()) {
    const [resume, mine] = await Promise.all([loadContinue().catch(() => []), loadMyList().catch(() => [])]);
    if (resume.length) {
      const r = row('Продолжить просмотр', resume, { more: '/my/', notes: resume.map((d) => `Серия ${d.lastEpisode}`) });
      // a card opens the episode the viewer stopped at, not the series page
      r.querySelectorAll('.dcard').forEach((a, i) => { a.href = watchUrl(resume[i].id, resume[i].lastEpisode, { resume: true }); });
      rows.push(r);
    }
    if (mine.length) rows.push(row('Мой список', mine, { more: '/my/' }));
    // personal order for a signed-in viewer (rules: /recommendations); the general one if that fails
    recommended = await loadDramas({ limit: 12 }).catch(() => all);
  }
  const trendingIds = new Set(trending.map((d) => d.id));
  const popular = [...trending, ...all.filter((d) => !trendingIds.has(d.id))].slice(0, PHONE_GRID);
  if (popular.length) rows.push(popularGrid(popular));
  if (all.length < 4 && all.length) {
    const r = row('Смотреть сейчас', all, { more: catalogUrl() });
    r.classList.add('desktop-only');
    rows.push(r);
  }
  if (fresh.length && all.length >= 4) rows.push(row('Новинки', fresh, { more: catalogUrl('', 'new') }));
  if (top.length && all.length >= 4) {
    const r = row('Топ-10', top, { more: catalogUrl('', 'top'), ranked: true });
    r.classList.add('desktop-only');
    rows.push(r);
  }
  if (all.length >= 4 && recommended.length) {
    const r = row('Рекомендуем', recommended.slice(0, 12), { more: catalogUrl() });
    r.querySelector('.row-head')?.after(recoNote());
    rows.push(r);
  }
  $('#rows').replaceChildren(...(rows.length ? rows : [h('section', { class: 'wrap catalog-empty' },
    h('h2', {}, 'Сериалы не найдены'),
    h('a', { class: 'btn btn-secondary', href: '/support/' }, 'Связаться с нами'))]));
}

initHeader();
render();
