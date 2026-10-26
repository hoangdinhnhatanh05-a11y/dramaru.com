// Catalog: genre chips, sort tabs (recommended / new / popular), a grid with "show more".

import { $, cfg, h, initHeader } from './core.js';
import {
  adultConfirmed, card, catalogUrl, cleanTag, confirmAdult, loadDramas, loadGenres, tagChip,
} from './catalog-data.js';

const PAGE = 24;
const params = new URLSearchParams(location.search);
const tag = cleanTag(params.get('tag'));
const sort = ['new', 'top'].includes(params.get('sort')) ? params.get('sort') : '';

const grid = $('#grid');
const more = $('#more');
let offset = 0;

const title = tag || { new: 'Новинки', top: 'Популярные' }[sort] || 'Жанры';
$('#catalog-title').textContent = title;
document.title = `${title} — ${cfg.APP_NAME}`;

for (const a of document.querySelectorAll('.sort-tabs a')) {
  a.href = catalogUrl(tag, a.dataset.sort);
  if (a.dataset.sort === sort) a.setAttribute('aria-current', 'page');
}

async function renderChips() {
  const genres = await loadGenres().catch(() => []);
  const all = h('a', { class: `chip${tag ? '' : ' is-active'}`, href: catalogUrl('', sort), 'aria-current': tag ? false : 'page' }, 'Все');
  const chips = genres.map((g) => {
    const c = tagChip(g, g === tag);
    c.href = catalogUrl(g, sort);
    return c;
  });
  const bar = $('#chips');
  bar.replaceChildren(all, ...chips);
  // on phones the chips are one sideways-scrolling line; keep the chosen genre in view
  const active = bar.querySelector('.is-active');
  const overflow = active.getBoundingClientRect().right - bar.getBoundingClientRect().right;
  if (overflow > 0) bar.scrollLeft += overflow + 16;
}

async function loadMore() {
  more.disabled = true;
  try {
    const list = await loadDramas({ tag, sort, offset, limit: PAGE });
    if (offset === 0) grid.replaceChildren();
    if (offset === 0 && !list.length) grid.append(h('p', { class: 'muted' }, 'В этом жанре пока нет сериалов.'));
    grid.append(...list.map((d) => card(d)));
    offset += list.length;
    more.hidden = list.length < PAGE;
  } catch {
    if (offset === 0) grid.replaceChildren(h('p', { class: 'alert error' }, 'Не удалось загрузить сериалы. Обновите страницу.'));
  } finally {
    more.disabled = false;
  }
}

more.addEventListener('click', loadMore);

// 18+ series are hidden until the viewer confirms their age (age-rating.md 6.1)
const adult = $('#adult');
if (!adultConfirmed()) {
  adult.hidden = false;
  adult.addEventListener('click', async () => {
    if (await confirmAdult()) location.reload();
  });
}
initHeader();
renderChips();
loadMore();
