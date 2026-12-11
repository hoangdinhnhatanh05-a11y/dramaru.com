// Catalog: genre chips (folded to two rows on wider screens), sort tabs (recommended / new / trending / top), a grid with "show more".

import { $, cfg, h, initHeader } from './core.js';
import {
  adultConfirmed, card, catalogUrl, cleanTag, confirmAdult, loadDramas, loadGenres, recoNote, tagChip,
} from './catalog-data.js';

const PAGE = 24;
const params = new URLSearchParams(location.search);
const staticTag = cleanTag(document.body?.dataset?.genreTag);
const tag = cleanTag(params.get('tag')) || staticTag;
const sort = ['new', 'trending', 'top'].includes(params.get('sort')) ? params.get('sort') : '';

const grid = $('#grid');
const hasSsrGrid = Boolean(grid.querySelector('.dcard'));
const more = $('#more');
let offset = 0;

const title = tag || { new: 'Новинки', trending: 'Популярные', top: 'Топ' }[sort] || 'Жанры';
if (!staticTag || sort) {
  $('#catalog-title').textContent = title;
  document.title = `${title} — ${cfg.APP_NAME}`;
}

// «Рекомендуем» is ranked by recommendation technologies: say so under the tabs
if (!sort) $('.sort-tabs').after(recoNote());

for (const a of document.querySelectorAll('.sort-tabs a')) {
  a.href = catalogUrl(tag, a.dataset.sort);
  if (a.dataset.sort === sort) a.setAttribute('aria-current', 'page');
}

async function renderChips() {
  const bar = $('#chips');
  // The build already renders the full genre list. Reusing it avoids a second get_drama_genres
  // request and keeps the chips from changing after the page has painted.
  if (bar.querySelector('.chip') && !adultConfirmed()) {
    syncChips(bar);
    finishChips(bar);
    return;
  }
  const genres = await loadGenres().catch(() => null);
  if (!genres) {
    if (bar.querySelector('.chip')) {
      syncChips(bar);
      finishChips(bar);
    }
    return;
  }
  const all = h('a', { class: 'chip', href: catalogUrl('', sort), 'data-tag': '' }, 'Все');
  const chips = genres.map((g) => {
    const c = tagChip(g, false);
    c.href = catalogUrl(g, sort);
    return c;
  });
  bar.replaceChildren(all, ...chips);
  syncChips(bar);
  finishChips(bar);
}

// The SSR list is complete, but the query string can still change the active tag and the sort.
// Update those in place instead of fetching the same tags from the server.
function syncChips(bar) {
  for (const chip of bar.querySelectorAll('.chip')) {
    const value = chip.dataset.tag ?? '';
    chip.href = catalogUrl(value, sort);
    const active = value === tag;
    chip.classList.toggle('is-active', active);
    if (active) chip.setAttribute('aria-current', 'page');
    else chip.removeAttribute('aria-current');
  }
}

function finishChips(bar) {
  if (phone.matches) {
    // on phones the chips are one sideways-scrolling line; keep the chosen genre in view
    const active = bar.querySelector('.is-active');
    const overflow = active.getBoundingClientRect().right - bar.getBoundingClientRect().right;
    if (overflow > 0) bar.scrollLeft += overflow + 16;
  }
  foldChips(bar);
}

// Wider screens: the chips wrap, so show the first CHIP_ROWS rows and open CHIP_STEP more per click.
const CHIP_ROWS = 2;
const CHIP_STEP = 5;
const phone = matchMedia('(max-width: 759px)');
let chipRows = CHIP_ROWS;

function foldChips(bar) {
  const chips = [...bar.querySelectorAll('.chip')];
  for (const c of chips) c.hidden = false;
  bar.querySelector('.chips-toggle')?.remove();
  if (phone.matches || !chips.length) return;

  const rowOf = (el) => el.offsetTop;
  const tops = [...new Set(chips.map(rowOf))].sort((a, b) => a - b);
  if (tops.length <= CHIP_ROWS) return;
  // the chosen genre is never folded away
  const activeRow = tops.indexOf(rowOf(bar.querySelector('.is-active') ?? chips[0]));
  while (activeRow >= chipRows) chipRows += CHIP_STEP;

  const done = tops.length <= chipRows;
  const toggle = h('button', { type: 'button', class: `chips-toggle${done ? ' is-less' : ''}`, 'aria-expanded': String(chipRows > CHIP_ROWS) },
    done ? 'Свернуть' : 'Ещё жанры');
  toggle.addEventListener('click', () => {
    chipRows = done ? CHIP_ROWS : chipRows + CHIP_STEP;
    foldChips(bar);
    bar.querySelector('.chips-toggle')?.focus();
  });
  if (!done) for (const c of chips) if (rowOf(c) >= tops[chipRows]) c.hidden = true;
  bar.append(toggle);
  // the button sits at the end of the last open row: fold chips until it fits there
  const lastTop = tops[Math.min(chipRows, tops.length) - 1];
  const shown = chips.filter((c) => !c.hidden);
  while (!done && rowOf(toggle) > lastTop && shown.length > 1) {
    const c = shown.pop();
    if (c.classList.contains('is-active')) break;
    c.hidden = true;
  }
}

let foldTimer;
addEventListener('resize', () => {
  clearTimeout(foldTimer);
  foldTimer = setTimeout(() => foldChips($('#chips')), 150);
});

async function loadMore() {
  more.disabled = true;
  try {
    const list = await loadDramas({ tag, sort, offset, limit: PAGE });
    if (offset === 0) grid.replaceChildren();
    if (offset === 0 && !list.length) grid.append(h('p', { class: 'muted' }, 'В этом жанре нет сериалов.'));
    grid.append(...list.map((d) => card(d)));
    offset += list.length;
    more.hidden = list.length < PAGE;
  } catch {
    if (offset === 0 && !hasSsrGrid) grid.replaceChildren(h('p', { class: 'alert error' }, 'Не удалось загрузить сериалы. Обновите страницу.'));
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
