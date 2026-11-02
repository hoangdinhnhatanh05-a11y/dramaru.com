// Series data and the shared pieces of the catalog pages (cards, rows, genre chips).
// All of it is public: published series are readable by anyone (RLS), the episode list comes from
// get_drama_list, which returns play URLs only for episodes this viewer may watch.

import { h, loginUrl, sb, sessionUser } from './core.js';

export const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const compact = new Intl.NumberFormat('ru-RU', { notation: 'compact', maximumFractionDigits: 1 });
export const formatViews = (n) => compact.format(Number(n) || 0);

export const dramaUrl = (id) => `/drama/?id=${encodeURIComponent(id)}`;
import { watchUrl } from './watch-state.js';
export { watchUrl };
export const catalogUrl = (tag, sort) => {
  const q = new URLSearchParams();
  if (tag) q.set('tag', tag);
  if (sort) q.set('sort', sort);
  const s = q.toString();
  return s ? `/catalog/?${s}` : '/catalog/';
};

// Covers and videos come from the CDN over https, or from this site itself (the local demo serves
// them at /demo-media/). Anything else is not shown or played.
export function isMediaUrl(url) {
  if (typeof url !== 'string') return false;
  try {
    const u = new URL(url);
    return u.protocol === 'https:' || u.origin === location.origin;
  } catch {
    return false;
  }
}

const NEW_DAYS = 14;

// one shape for rows of the dramas table and for get_drama_channel()/search_dramas() items
export function fromRow(r) {
  return {
    id: r.id,
    title: r.title,
    description: r.description ?? '',
    cover: r.cover_url,
    tags: r.tags ?? [],
    views: r.play_count ?? 0,
    free: r.free_episodes ?? 0,
    landscape: r.orientation === 1,
    seasonGroup: r.season_group ?? null,
    season: r.season_number ?? null,
    ageRating: r.age_rating ?? 16,
    isNew: Date.now() - new Date(r.created_at) < NEW_DAYS * 86400000,
  };
}

export function fromMeta(m) {
  return {
    id: m.drama_id,
    title: m.drama_title,
    description: m.drama_description ?? '',
    cover: m.drama_cover_url,
    tags: m.tags ?? [],
    views: m.drama_play_times ?? 0,
    free: m.free_episodes ?? 0,
    episodes: m.drama_length,
    seasonGroup: m.season_group ?? null,
    season: m.season_number ?? null,
    ageRating: m.age_rating ?? 16,
    isNew: Boolean(m.new_release),
  };
}

const COLUMNS = 'id, title, description, cover_url, tags, play_count, free_episodes, created_at, sort_order, orientation, season_group, season_number, age_rating';

// ------------------------------------------------------------------ age marks (436-FZ, docs/legal/ru/age-rating.md)

// 18+ series stay hidden from rows, the catalog and search until the viewer confirms their age
// (age-rating.md 6.1). The confirmation is kept in this browser only.
const ADULT_KEY = 'dramaru.adult-confirmed';
export function adultConfirmed() {
  try {
    return localStorage.getItem(ADULT_KEY) === 'yes';
  } catch {
    return false;
  }
}

export const ageMark = (rating) => `${Number.isInteger(rating) ? rating : 16}+`;
export const visible = (list) => (adultConfirmed() ? list : list.filter((d) => d.ageRating < 18));

// resolves true once the viewer says they are 18 or older, false if they decline
export function confirmAdult() {
  return new Promise((resolve) => {
    const dialog = h('dialog', { class: 'dialog', 'aria-labelledby': 'adult-title' },
      h('h2', { id: 'adult-title' }, 'Сериалы для взрослых'),
      h('p', {}, 'Этот раздел содержит сериалы категории 18+, запрещённые для детей. Подтвердите, что вам исполнилось 18 лет.'),
      h('div', { class: 'dialog-actions' },
        h('button', { type: 'button', class: 'btn btn-secondary', onclick: () => close(false) }, 'Нет'),
        h('button', { type: 'button', class: 'btn btn-primary', onclick: () => close(true) }, 'Мне исполнилось 18 лет')));
    function close(ok) {
      if (ok) {
        try {
          localStorage.setItem(ADULT_KEY, 'yes');
        } catch {
          // private mode: the answer holds for this page only
        }
      }
      dialog.close();
      dialog.remove();
      resolve(ok);
    }
    dialog.addEventListener('cancel', (event) => {
      event.preventDefault();
      close(false);
    });
    document.body.append(dialog);
    dialog.showModal();
  });
}

// for a series page or the player: true when the viewer may see it (asks once for 18+)
export async function ageGate(drama) {
  if (drama.ageRating < 18 || adultConfirmed()) return true;
  return confirmAdult();
}

export async function loadChannel() {
  const { data, error } = await sb.rpc('get_drama_channel');
  if (error) throw error;
  return {
    banner: visible((data.loop ?? []).map(fromMeta)),
    top: visible((data.trending ?? []).map(fromMeta)),
    fresh: visible((data.new ?? []).map(fromMeta)),
    all: visible((data.recommend ?? []).map(fromMeta)),
  };
}

// a genre from the address bar goes into a PostgREST array filter: keep it a plain word list
export const cleanTag = (tag) => String(tag ?? '').replace(/[{}",\\()]/g, '').trim().slice(0, 60);

export async function loadDramas({ tag = '', sort = '', offset = 0, limit = 24 } = {}) {
  let q = sb.from('dramas').select(COLUMNS);
  if (!adultConfirmed()) q = q.lt('age_rating', 18);
  const t = cleanTag(tag);
  if (t) q = q.contains('tags', [t]);
  if (sort === 'new') q = q.order('created_at', { ascending: false });
  else if (sort === 'top') q = q.order('play_count', { ascending: false });
  else q = q.order('sort_order').order('created_at', { ascending: false });
  const { data, error } = await q.order('id').range(offset, offset + limit - 1);
  if (error) throw error;
  return data.map(fromRow);
}

// all seasons of a franchise (each season is its own series), in order
export async function loadSeasons(group) {
  if (!group) return [];
  const { data, error } = await sb.from('dramas').select(COLUMNS).eq('season_group', group).order('season_number');
  if (error) throw error;
  return data.map(fromRow);
}

export async function loadDrama(id) {
  const { data, error } = await sb.from('dramas').select(COLUMNS).eq('id', id).maybeSingle();
  if (error) throw error;
  return data ? fromRow(data) : null;
}

// episodes with { vid, order, vip (= locked for this viewer), play_url, cover_url, duration }
export async function loadEpisodes(id) {
  const { data, error } = await sb.rpc('get_drama_list', { p_drama_id: id });
  if (error) throw error;
  return data ?? [];
}

// Web recommendations stay public and identical for signed-in/guest viewers.
// Use the existing public catalog; never send web viewing preferences to the
// authenticated personalized related RPC used by the mobile app.
export async function loadRelated(id, limit = 6) {
  const source = await loadDrama(id);
  if (!source) return [];
  const items = [];
  for (let offset = 0; ; offset += 60) {
    const { data, error } = await sb.rpc('get_drama_catalog', {
      p_sort: 'top', p_offset: offset, p_page_size: 60, p_include_adult: adultConfirmed(),
    });
    if (error) throw error;
    items.push(...(data ?? []).map(fromMeta));
    if (!data || data.length < 60) break;
  }
  const normalize = (tag) => tag.trim().toLowerCase();
  const tags = new Set(source.tags.map(normalize));
  const seasons = new Map();
  for (const [index, item] of items.entries()) {
    if (item.id === id || !item.episodes || (source.seasonGroup && item.seasonGroup === source.seasonGroup)) continue;
    const key = item.seasonGroup || item.id;
    const previous = seasons.get(key);
    if (previous && (previous.item.season ?? Infinity) <= (item.season ?? Infinity)) continue;
    seasons.set(key, { item, index, shared: new Set(item.tags.map(normalize).filter((tag) => tags.has(tag))).size });
  }
  return visible([...seasons.values()].sort((a, b) => b.shared - a.shared || a.index - b.index)
    .slice(0, Math.min(12, Math.max(1, limit || 6))).map((r) => r.item));
}

export async function loadProgress(id) {
  if (!(await sessionUser())) return null;
  const { data, error } = await sb.rpc('get_drama_progress', { p_drama_id: id });
  if (error) throw error;
  return data;
}

// genres ordered by how many series have them
export async function loadGenres() {
  let q = sb.from('dramas').select('tags').limit(1000);
  if (!adultConfirmed()) q = q.lt('age_rating', 18);
  const { data, error } = await q;
  if (error) throw error;
  return countTags(data.map((r) => ({ tags: r.tags ?? [] })));
}

export function countTags(dramas) {
  const counts = new Map();
  for (const d of dramas) for (const t of d.tags) counts.set(t, (counts.get(t) ?? 0) + 1);
  return [...counts.entries()].sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0], 'ru')).map(([t]) => t);
}

// ------------------------------------------------------------------ pieces

export function poster(d, attrs = {}) {
  return isMediaUrl(d.cover)
    ? h('img', { src: d.cover, alt: '', loading: 'lazy', decoding: 'async', referrerpolicy: 'no-referrer', ...attrs })
    : h('span', { class: 'poster-empty', 'aria-hidden': 'true' });
}

export function card(d, { rank, note } = {}) {
  return h('a', { class: 'dcard', href: dramaUrl(d.id) },
    h('span', { class: 'dcard-poster' },
      poster(d),
      rank ? h('span', { class: 'dcard-rank', 'aria-label': `Место ${rank}` }, rank) : null,
      d.isNew || d.season > 1
        ? h('span', { class: 'dcard-badges' },
          d.isNew ? h('span', { class: 'dcard-badge' }, 'Новинка') : null,
          d.season > 1 ? h('span', { class: 'dcard-badge dcard-season' }, `Сезон ${d.season}`) : null)
        : null,
      h('span', { class: 'dcard-views', 'aria-label': `Просмотров: ${formatViews(d.views)}` }, `▶ ${formatViews(d.views)}`),
      h('span', { class: 'dcard-age', 'aria-label': `Возрастная категория ${ageMark(d.ageRating)}` }, ageMark(d.ageRating))),
    h('span', { class: 'dcard-title' }, d.title),
    note ? h('span', { class: 'dcard-note' }, note) : null);
}

export function row(title, dramas, { more, ranked, notes } = {}) {
  return h('section', { class: 'row' }, h('div', { class: 'wrap' },
    h('div', { class: 'row-head' },
      h('h2', {}, title),
      more ? h('a', { class: 'row-more', href: more }, 'Все ›') : null),
    h('div', { class: `cards${ranked ? ' cards-ranked' : ''}` }, dramas.map((d, i) => card(d, { rank: ranked ? i + 1 : 0, note: notes?.[i] })))));
}

export const tagChip = (tag, active = false) => h('a', {
  class: `chip${active ? ' is-active' : ''}`, href: catalogUrl(tag), 'aria-current': active ? 'page' : false,
}, tag);

const LOCK = () => h('span', { class: 'ep-lock', 'aria-label': 'доступно с ВИП' }, '🔒');

export function plural(n, one, few, many) {
  const m10 = n % 10;
  const m100 = n % 100;
  if (m10 === 1 && m100 !== 11) return one;
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return few;
  return many;
}

export function episodeGrid(dramaId, episodes, current = 0) {
  return h('ol', { class: 'episodes' }, episodes.map((e) => h('li', {},
    h('a', {
      class: `ep${e.vip ? ' is-locked' : ''}${e.order === current ? ' is-current' : ''}`,
      href: watchUrl(dramaId, e.order),
      'aria-current': e.order === current ? 'page' : false,
      'aria-label': `Серия ${e.order}${e.vip ? ', доступна с ВИП' : ''}`,
    }, String(e.order), e.vip ? LOCK() : null))));
}

// ------------------------------------------------------------------ the viewer's own lists (signed in)

// "Продолжить просмотр": series with the last watched episode, newest first
export async function loadContinue() {
  const { data, error } = await sb.rpc('get_continue_watching');
  if (error) throw error;
  return visible((data ?? []).map((r) => ({ ...fromMeta(r.drama_meta), lastEpisode: r.episode_number })));
}

export async function loadMyList() {
  const { data, error } = await sb.rpc('get_my_list');
  if (error) throw error;
  return visible((data ?? []).map(fromMeta));
}

// "♡ В мой список" (the same list as "Мой список" in the app). A guest gets a link to log in.
export async function followButton(dramaId) {
  const here = location.pathname + location.search;
  if (!(await sessionUser())) {
    return h('a', { class: 'btn btn-secondary follow', href: loginUrl(here) }, '♡ В мой список');
  }
  const button = h('button', { type: 'button', class: 'btn btn-secondary follow', 'aria-pressed': 'false' }, '♡ В мой список');
  const paint = (on) => {
    button.setAttribute('aria-pressed', String(on));
    button.textContent = on ? '♥ В моём списке' : '♡ В мой список';
  };
  const { data } = await sb.rpc('is_favorite', { p_drama_id: dramaId });
  paint(Boolean(data));
  button.addEventListener('click', async () => {
    button.disabled = true;
    const { data: result, error } = await sb.rpc('toggle_favorite', { p_drama_id: dramaId });
    if (!error) paint(Boolean(result?.is_favorite));
    button.disabled = false;
  });
  return button;
}

// "Сезон 1 · Сезон 2 · …" on the series page; the current one is marked
export function seasonSwitch(seasons, currentId) {
  return h('nav', { class: 'seasons', 'aria-label': 'Сезоны' }, seasons.map((s) => h('a', {
    class: `chip${s.id === currentId ? ' is-active' : ''}`,
    href: dramaUrl(s.id),
    'aria-current': s.id === currentId ? 'page' : false,
  }, `Сезон ${s.season ?? '?'}`)));
}
