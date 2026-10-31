// Search by title or genre (search_dramas ignores case and accents on the server).

import { $, h, initHeader, sb } from './core.js';
import { adultConfirmed, card, fromMeta, visible } from './catalog-data.js';

const form = $('#search-form');
const input = $('#q');
const results = $('#results');
let generation = 0;

async function search(query) {
  const current = ++generation;
  const q = query.trim().slice(0, 100);
  if (!q) {
    results.replaceChildren();
    return;
  }
  results.replaceChildren(h('p', { class: 'muted' }, 'Ищем…'));
  // the server leaves 18+ out unless the viewer has opted in on this device
  const { data, error } = await sb.rpc('search_dramas', { p_query: q, p_include_adult: adultConfirmed() });
  if (current !== generation) return;
  if (error) {
    results.replaceChildren(h('p', { class: 'alert error' }, 'Поиск временно недоступен. Попробуйте позже.'));
    return;
  }
  const list = visible((data ?? []).map(fromMeta));
  results.replaceChildren(...(list.length ? list.map((d) => card(d)) : [h('p', { class: 'muted' }, `По запросу «${q}» ничего не найдено.`)]));
}

form.addEventListener('submit', (event) => {
  event.preventDefault();
  const q = input.value.trim();
  history.replaceState(null, '', q ? `/search/?q=${encodeURIComponent(q)}` : '/search/');
  search(q);
});

initHeader();
input.value = new URLSearchParams(location.search).get('q') ?? '';
input.focus();
search(input.value);
