// Watching an episode on the site: vertical player, episode list, next episode at the end.
//
// The play URL comes only from get_drama_list, which leaves it empty for episodes this viewer may not
// watch (locked without VIP); such episodes show the VIP notice instead of the video. Signed CDN links
// expire, so the list is fetched again on every episode change.

import { $, cfg, fill, h, initHeader, rpc, sb, sessionUser } from './core.js';
import {
  ageGate, ageMark, card, dramaUrl, episodeGrid, followButton, formatViews, isMediaUrl, loadDrama, loadDramas, loadEpisodes,
  loadSeasons, plural, poster, seasonSwitch, tagChip, UUID, watchUrl,
} from './catalog-data.js';

const params = new URLSearchParams(location.search);
const id = params.get('id') ?? '';
let ep = Math.max(1, Number.parseInt(params.get('ep'), 10) || 1);

const video = $('#video');
const lock = $('#lock');
const info = $('#info');
const playerError = $('#player-error');
const prevBtn = $('#prev');
const nextBtn = $('#next');

let drama = null;
let episodes = [];
let hls = null;
let user = null;
let counted = null; // episode id whose play was already counted
let lastSaved = 0;
let ageTimer = null;
const ageOverlay = $('#age-overlay');

// 436-FZ: the age mark in a corner of the frame for the first 5 seconds of every episode, at least
// 5% of the frame (docs/legal/ru/age-rating.md 4.x); sized in CSS
function flashAgeMark() {
  clearTimeout(ageTimer);
  ageOverlay.textContent = ageMark(drama.ageRating);
  ageOverlay.hidden = false;
  ageTimer = setTimeout(() => { ageOverlay.hidden = true; }, 5000);
}
let follow = null; // "♡ В мой список", built once per page
let seasons = []; // all seasons of this franchise (each is its own series), when there are several
const nextSeason = () => seasons.find((s) => (s.season ?? 0) > (drama.season ?? 0));

const current = () => episodes.find((e) => e.order === ep);

/* ---------------------------------------------------------------- paused panel and details sheet */
// Same as the app: on pause the frame shows the title, the episode and «Подробнее»; that opens a sheet with
// the series, "Смотреть" / "В мой список", the full synopsis and «Похожие сериалы». The video stays paused.

const paused = $('#paused');
const details = $('#details');
const SIMILAR_MIN = 6;
const SIMILAR_MAX = 12;
let similar = null; // loaded once per page

const episodeCount = () => `${episodes.length} ${plural(episodes.length, 'серия', 'серии', 'серий')}`;

function showPaused() {
  if (video.ended || !video.currentTime || !lock.hidden || details.open) return;
  $('#paused-title').textContent = drama.title;
  $('#paused-age').textContent = ageMark(drama.ageRating);
  $('#paused-meta').textContent = [`Серия ${ep} из ${episodes.length}`, drama.tags.slice(0, 2).join(', ')].filter(Boolean).join(' · ');
  $('#paused-desc').textContent = drama.description ?? '';
  paused.hidden = false;
}

// the same first genre by popularity, topped up with popular series; never this series or its other seasons
async function loadSimilar() {
  const tag = drama.tags[0];
  const [same, popular] = await Promise.all([
    tag ? loadDramas({ tag, sort: 'top', limit: SIMILAR_MAX + 4 }) : [],
    loadDramas({ sort: 'top', limit: SIMILAR_MAX + 4 }),
  ]);
  const skip = (d) => d.id === drama.id || (drama.seasonGroup && d.seasonGroup === drama.seasonGroup);
  const seen = new Set();
  const out = [];
  const take = (list, upTo) => {
    for (const d of list) {
      if (out.length >= upTo) return;
      if (skip(d) || seen.has(d.id)) continue;
      seen.add(d.id);
      out.push(d);
    }
  };
  take(same, SIMILAR_MAX);
  take(popular, SIMILAR_MIN);
  return out;
}

async function openDetails() {
  paused.hidden = true;
  video.pause();
  const grid = h('div', { class: 'grid3' }, h('p', { class: 'muted' }, 'Загружаем…'));
  const followHere = await followButton(drama.id);
  fill($('#details-body'),
    h('button', { type: 'button', class: 'sheet-close', 'aria-label': 'Закрыть', onclick: () => details.close() }, '✕'),
    h('div', { class: 'sheet-head' },
      h('span', { class: 'sheet-poster' }, poster(drama)),
      h('div', { class: 'sheet-text' },
        h('h2', { class: 'sheet-title', id: 'details-title' }, drama.title),
        h('p', { class: 'sheet-meta' },
          h('span', { class: 'age-mark' }, ageMark(drama.ageRating)), ` ${episodeCount()} · ▶ ${formatViews(drama.views)}`),
        drama.tags.length ? h('div', { class: 'chips' }, drama.tags.map((t) => tagChip(t))) : null)),
    h('div', { class: 'actions sheet-actions' },
      h('button', {
        type: 'button', class: 'btn btn-primary', onclick: () => { details.close(); video.play().catch(() => {}); },
      }, '▶ Смотреть'),
      followHere),
    drama.description ? h('p', { class: 'drama-desc' }, drama.description) : null,
    h('h3', { class: 'sheet-subtitle' }, 'Похожие сериалы'),
    grid,
  );
  details.showModal();
  try {
    similar ??= await loadSimilar();
    // a similar series opens straight in the player; the browser's back button returns here
    grid.replaceChildren(...(similar.length
      ? similar.map((d) => Object.assign(card(d), { href: watchUrl(d.id) }))
      : [h('p', { class: 'muted' }, 'Пока нет похожих сериалов.')]));
  } catch {
    grid.replaceChildren(h('p', { class: 'muted' }, 'Не удалось загрузить похожие сериалы.'));
  }
}

$('#paused-more').addEventListener('click', openDetails);
details.addEventListener('click', (event) => {
  if (event.target === details) details.close(); // a tap on the backdrop
});
details.addEventListener('close', async () => {
  // "В мой список" may have changed in the sheet: repaint the button beside the player
  if (user) {
    follow = await followButton(drama.id);
    renderInfo(current());
  }
  if (video.paused) showPaused();
});
video.addEventListener('pause', showPaused);
video.addEventListener('play', () => { paused.hidden = true; });

function stopVideo() {
  if (hls) {
    hls.destroy();
    hls = null;
  }
  video.pause();
  video.removeAttribute('src');
  video.load();
}

// .m3u8 goes through hls.js (MediaSource) wherever it is supported, without a worker (CSP); native
// HLS only as a fallback. Recent Chrome answers "maybe" to canPlayType for HLS but fails on some
// streams, so canPlayType alone is not a reliable test.
function attach(url) {
  const isHls = /\.m3u8$/i.test(new URL(url).pathname);
  if (isHls && window.Hls?.isSupported()) {
    hls = new window.Hls({ enableWorker: false });
    hls.on(window.Hls.Events.ERROR, (_, data) => {
      if (data.fatal) showError();
    });
    hls.loadSource(url);
    hls.attachMedia(video);
  } else {
    video.src = url;
  }
}

function showError() {
  playerError.textContent = 'Не удалось воспроизвести серию. Обновите страницу или попробуйте позже.';
  playerError.hidden = false;
}

function renderInfo(e) {
  const tags = drama.tags.length ? h('div', { class: 'chips' }, drama.tags.map((t) => tagChip(t))) : null;
  fill(info,
    h('nav', { class: 'crumbs', 'aria-label': 'Навигация' },
      h('a', { href: '/' }, 'Главная'), ' › ',
      h('a', { href: dramaUrl(drama.id) }, drama.title), ' › ',
      h('span', {}, `Серия ${ep}`)),
    h('h1', { class: 'watch-title' }, `Серия ${ep}`),
    h('a', { class: 'watch-drama', href: dramaUrl(drama.id) }, drama.title),
    seasons.length > 1 ? seasonSwitch(seasons, drama.id) : null,
    follow ? h('div', { class: 'actions watch-actions' }, follow) : null,
    tags,
    drama.description ? h('p', { class: 'drama-desc' }, drama.description) : null,
    h('h2', { class: 'watch-episodes-title' }, `Серии (${episodes.length})`),
    episodeGrid(drama.id, episodes, ep),
    h('p', { class: 'hero-note' }, h('span', { class: 'age-mark' }, ageMark(drama.ageRating)), ' Создано с использованием технологий искусственного интеллекта.'),
  );
  // in-page navigation between episodes, keeping the player
  for (const a of info.querySelectorAll('.episodes a')) {
    a.addEventListener('click', (event) => {
      event.preventDefault();
      go(Number(new URL(a.href).searchParams.get('ep')), true);
    });
  }
  document.title = `${drama.title}, серия ${ep} — ${cfg.APP_NAME}`;
  prevBtn.disabled = !episodes.some((x) => x.order < ep);
  // after the last episode of a season: the next season's first episode
  const last = !episodes.some((x) => x.order > ep);
  const following = last ? nextSeason() : null;
  nextBtn.disabled = last && !following;
  nextBtn.textContent = following ? `Сезон ${following.season} ›` : 'Следующая ›';
  return e;
}

function show(e, autoplay) {
  stopVideo();
  paused.hidden = true;
  playerError.hidden = true;
  video.poster = isMediaUrl(e?.cover_url) ? e.cover_url : '';
  if (!e) {
    lock.hidden = true;
    playerError.textContent = 'Такой серии нет.';
    playerError.hidden = false;
    return;
  }
  if (e.vip || !e.play_url) {
    // locked for this viewer: no URL was sent, nothing to play
    $('#lock-title').textContent = `Серия ${e.order} доступна с ВИП-доступом`;
    $('#lock-login').hidden = Boolean(user);
    $('#lock-login').href = `/login/?next=${encodeURIComponent(watchUrl(drama.id, e.order))}`;
    lock.hidden = false;
    video.controls = false;
    return;
  }
  if (!isMediaUrl(e.play_url)) {
    showError();
    return;
  }
  lock.hidden = true;
  video.controls = true;
  attach(e.play_url);
  if (autoplay) video.play().catch(() => {});
}

async function go(target, autoplay) {
  if (!episodes.some((x) => x.order === target)) return;
  ep = target;
  history.pushState(null, '', watchUrl(drama.id, ep));
  try {
    episodes = await loadEpisodes(drama.id); // fresh signed links
  } catch {
    // keep the old list; a stale link shows the error below
  }
  const e = current();
  renderInfo(e);
  show(e, autoplay);
  window.scrollTo({ top: 0 });
}

prevBtn.addEventListener('click', () => {
  const prev = episodes.filter((x) => x.order < ep).at(-1);
  if (prev) go(prev.order, true);
});
function goNext() {
  const next = episodes.find((x) => x.order > ep);
  if (next) {
    go(next.order, true);
    return;
  }
  const season = nextSeason();
  if (season) location.assign(watchUrl(season.id, 1));
}
nextBtn.addEventListener('click', goNext);
video.addEventListener('ended', goNext);
video.addEventListener('error', () => {
  if (video.getAttribute('src')) showError();
});

// play counter (once per episode view) and, for signed-in viewers, "continue watching" in the app
video.addEventListener('playing', () => {
  const e = current();
  if (e && counted !== e.vid) {
    counted = e.vid;
    flashAgeMark();
    sb.rpc('record_play', { p_episode_id: e.vid }).then(() => {}, () => {});
  }
});
function saveProgress(force) {
  if (!user || !drama || !video.currentTime) return;
  if (!force && Date.now() - lastSaved < 10000) return;
  lastSaved = Date.now();
  rpc('save_progress', {
    p_drama_id: drama.id, p_episode_number: ep, p_position_seconds: Math.floor(video.currentTime),
  }).catch(() => {});
}
video.addEventListener('timeupdate', () => saveProgress(false));
video.addEventListener('pause', () => saveProgress(true));

window.addEventListener('popstate', () => {
  const back = Number.parseInt(new URLSearchParams(location.search).get('ep'), 10) || 1;
  ep = back;
  const e = current();
  renderInfo(e);
  show(e, false);
});

async function start() {
  if (!UUID.test(id)) {
    info.replaceChildren(h('p', { class: 'alert error' }, 'Сериал не найден.'));
    return;
  }
  user = await sessionUser();
  try {
    [drama, episodes, follow] = await Promise.all([loadDrama(id), loadEpisodes(id), followButton(id)]);
    seasons = drama ? await loadSeasons(drama.seasonGroup).catch(() => []) : [];
  } catch {
    info.replaceChildren(h('p', { class: 'alert error' }, 'Не удалось загрузить серию. Обновите страницу.'));
    return;
  }
  if (!drama || !episodes.length) {
    info.replaceChildren(h('p', { class: 'alert error' }, 'Сериал не найден или в нём пока нет серий.'));
    return;
  }
  if (!(await ageGate(drama))) {
    location.replace('/');
    return;
  }
  if (!current()) ep = episodes[0].order;
  // horizontal series (orientation = 1) get a 16:9 player instead of the vertical one
  $('.watch-grid').classList.toggle('is-landscape', drama.landscape);
  history.replaceState(null, '', watchUrl(drama.id, ep));
  const e = current();
  renderInfo(e);
  show(e, false);
}

initHeader();
start();
