// Watching an episode on the site: vertical player, episode list, next episode at the end.
//
// The play URL comes only from get_drama_list, which leaves it empty for episodes this viewer may not
// watch; locked episodes offer a coin unlock or VIP access instead of the video. Signed CDN links
// expire, so the list is fetched again on every episode change.

import { $, cfg, fill, h, initHeader, rpc, sb, sessionUser } from './core.js';
import {
  ageGate, ageMark, card, dramaUrl, episodeGrid, followButton, formatViews, isMediaUrl, loadDrama, loadEpisodes,
  loadProgress, loadRelated, loadSeasons, plural, poster, seasonSwitch, UUID, watchUrl,
} from './catalog-data.js';
import { PlaybackEngagement } from './playback-engagement.js';
import { resumeSeconds, resumeTarget } from './watch-state.js';
import { initEpisodeReport } from './episode-report.js';
import { initCoinUnlock } from './coin-unlock.js';
import { flushMetrics, perfNow, recordGuestWatch, recordVideoMetric } from './telemetry.js';

const params = new URLSearchParams(location.search);
const id = params.get('id') ?? '';
let ep = Math.max(1, Number.parseInt(params.get('ep'), 10) || 1);

const video = $('#video');
const lock = $('#lock');
const info = $('#info');
const playerError = $('#player-error');
const prevBtn = $('#prev');
const nextBtn = $('#next');
const finished = $('#finished');

let drama = null;
let episodes = [];
let hls = null;
let user = null;
let ageShown = null;
let engagement = new PlaybackEngagement();
let lastSaved = 0;
let ageTimer = null;
let activeEpisode = null;
let mediaReady = false;
let pendingSeek = null;
let restoring = false;
let autoplayWanted = false;
let navigation = 0;
let playbackRevision = 0;
let playAttempt = 0;
let leavingPage = false;
let returnPosition = 0;
let pendingProgress = null;
let savingProgress = false;
let retryProgress = false;
let recoveryPosition = 0;
let mediaAttachAt = null;
let mediaIsHls = false;
let mediaLoadLogged = false;
let playRequestAt = null;
let startupLogged = false;
let rebufferStartAt = null;
let guestReportedPlayed = 0;
const ageOverlay = $('#age-overlay');

// Dubbed episodes: play_url is an HLS master playlist with one audio track per language
// (audio_tracks); subtitles (WebVTT, subtitles[].url) are separate files. Each account's
// preferred language (default 'ru') and subtitles switch (default on) are stored in the DB via
// get_my_media_language / set_my_media_language and cached per user in localStorage.
// Subtitles are switched in the browser's own controls (Chrome: the ⋮ menu, Firefox/Safari: their
// subtitles button), which appear once the episode's <track> is attached; key "c" like YouTube.
const langTools = $('#lang-tools');
const langSelect = $('#audio-lang');
const DEFAULT_LANG = 'ru';
const LANG_KEY = 'media_audio_lang';
const SUBS_KEY = 'media_subtitles_on';
let subsUrl = null;
let subsRevision = 0;

function prefKey(base) {
  return `${base}.${user?.id ?? 'guest'}`;
}
function pref(base) {
  try { return localStorage.getItem(prefKey(base)); } catch { return null; }
}
function savePref(base, value) {
  try { localStorage.setItem(prefKey(base), value); } catch { /* private mode: this page only */ }
}
function preferredLang() {
  return pref(LANG_KEY) || DEFAULT_LANG;
}
function subtitlesWanted() {
  return pref(SUBS_KEY) !== '0';
}
function saveRemoteLang({ lang = null, subtitlesOn = null }) {
  if (!user || user.is_anonymous) return;
  rpc('set_my_media_language', { p_lang: lang, p_subtitles_on: subtitlesOn }).catch(() => {});
}

// the chosen language (default 'ru') if the episode has it, else its default track
function currentTrack(e) {
  const tracks = e?.audio_tracks ?? [];
  const want = preferredLang();
  return tracks.find((t) => t.lang === want) ?? tracks.find((t) => t.default) ?? tracks[0] ?? null;
}

// subtitles of the chosen language if available, else the language being heard
function currentSubtitles(e) {
  const subs = (e?.subtitles ?? []).filter((s) => s.url);
  const want = preferredLang();
  const trackLang = currentTrack(e)?.lang;
  return subs.find((s) => s.lang === want) ?? subs.find((s) => s.lang === trackLang) ?? null;
}

function renderLanguage(e) {
  const tracks = e?.audio_tracks ?? [];
  const playable = Boolean(e && !e.vip && e.play_url);
  langTools.hidden = !playable || tracks.length < 2;
  if (langTools.hidden) return;
  const cur = currentTrack(e);
  fill(langSelect, tracks.map((t) => h('option', { value: t.lang, selected: t.lang === cur?.lang }, t.name)));
}

// hls.js: the audio track of the chosen language (NAME/LANGUAGE of the master playlist)
function applyAudio() {
  const track = currentTrack(activeEpisode);
  if (!track) return;
  const code = (track.hls_lang ?? track.lang).toLowerCase();
  const match = (t) => t.name === track.name || (t.lang ?? '').toLowerCase() === code;
  if (hls) {
    const index = hls.audioTracks?.findIndex(match) ?? -1;
    if (index >= 0 && hls.audioTrack !== index) hls.audioTrack = index;
  } else if (video.audioTracks) {
    // Safari plays HLS natively and lists the tracks on the element
    const list = [...video.audioTracks];
    const pick = list.find((t) => t.label === track.name || t.language.toLowerCase() === code);
    if (pick) for (const t of list) t.enabled = t === pick;
  }
}

function clearSubtitles() {
  subsRevision++;
  for (const t of video.querySelectorAll('track')) t.remove();
  if (subsUrl) URL.revokeObjectURL(subsUrl);
  subsUrl = null;
}

// the episode's subtitles track, once attached
function subtitlesTrack() {
  return video.querySelector('track')?.track ?? null;
}

function showSubtitles() {
  const track = subtitlesTrack();
  if (track) track.mode = subtitlesWanted() ? 'showing' : 'hidden';
}

// The .vtt comes from the API (CORS allowed) and is shown from a blob: URL, so the <video> needs no
// crossorigin attribute (the CDN of single-file episodes sends no CORS headers). It is attached even
// when subtitles are off, so the browser's controls offer to turn them on.
async function applySubtitles() {
  clearSubtitles();
  const revision = subsRevision;
  const e = activeEpisode;
  const lang = currentTrack(e)?.lang;
  const sub = currentSubtitles(e);
  if (!sub) return;
  try {
    const res = await fetch(sub.url, { credentials: 'omit' });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const text = await res.text();
    if (revision !== subsRevision || e !== activeEpisode || !text.startsWith('WEBVTT')) return;
    subsUrl = URL.createObjectURL(new Blob([text], { type: 'text/vtt' }));
    video.append(h('track', { kind: 'subtitles', srclang: lang, label: sub.name, src: subsUrl }));
    showSubtitles();
  } catch {
    // subtitles are optional: the episode keeps playing without them
  }
}

langSelect.addEventListener('change', () => {
  const lang = langSelect.value;
  savePref(LANG_KEY, lang);
  saveRemoteLang({ lang });
  applyAudio();
  applySubtitles();
});
// on = subtitles show by themselves on this and every next episode that has them; turning them on
// or off in the browser's controls is remembered the same way
video.textTracks?.addEventListener('change', () => {
  const track = subtitlesTrack();
  if (!track) return;
  const on = track.mode === 'showing';
  if (on !== subtitlesWanted()) {
    savePref(SUBS_KEY, on ? '1' : '0');
    saveRemoteLang({ subtitlesOn: on });
  }
});
function toggleCc() {
  const next = !subtitlesWanted();
  savePref(SUBS_KEY, next ? '1' : '0');
  saveRemoteLang({ subtitlesOn: next });
  showSubtitles();
}
// "c" like YouTube, unless the viewer is typing somewhere
document.addEventListener('keydown', (event) => {
  if (event.key !== 'c' && event.key !== 'C' && event.key !== 'с' && event.key !== 'С') return;
  if (event.ctrlKey || event.metaKey || event.altKey || !subtitlesTrack()) return;
  if (event.target.closest?.('input, textarea, select, [contenteditable="true"], dialog[open]')) return;
  event.preventDefault();
  toggleCc();
});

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
const coinUnlock = initCoinUnlock({
  getTarget: () => ({dramaId:drama.id,episodeId:current().vid,order:ep}),
  onUnlocked: order => go(order,true,{push:false,requireFresh:true}),
});

/* ---------------------------------------------------------------- paused panel and details sheet */
// Same as the app: on pause the frame shows the title, the episode and «Подробнее»; that opens a sheet with
// the series, "Смотреть" / "В мой список", the full synopsis and «Похожие сериалы». The video stays paused.

const paused = $('#paused');
const details = $('#details');
let similar = null; // loaded once per page

const episodeCount = () => `${episodes.length} ${plural(episodes.length, 'серия', 'серии', 'серий')}`;

function showPaused() {
  if (!drama || !activeEpisode || !finished.hidden || video.ended || !video.currentTime || !lock.hidden || details.open || $('#report-dialog').open) return;
  $('#paused-title').textContent = drama.title;
  $('#paused-age').textContent = ageMark(drama.ageRating);
  $('#paused-meta').textContent = `Серия ${ep} из ${episodes.length}`;
  $('#paused-desc').textContent = drama.description ?? '';
  paused.hidden = false;
}

// Same related-series ranking and age filter as the mobile apps.
async function renderRelated(container) {
  container.replaceChildren(h('p', { class: 'muted' }, 'Загружаем…'));
  try {
    similar ??= loadRelated(drama.id, 6).catch((error) => { similar = null; throw error; });
    const items = await similar;
    container.replaceChildren(items.length
      ? h('div', { class: 'grid3' }, items.map((d) => Object.assign(card(d), { href: watchUrl(d.id) })))
      : h('p', { class: 'muted' }, 'Другие сериалы не найдены.'));
  } catch {
    container.replaceChildren(
      h('p', { class: 'muted' }, 'Не удалось загрузить рекомендации.'),
      h('button', { type: 'button', class: 'btn btn-secondary', onclick: () => renderRelated(container) }, 'Попробовать ещё раз'));
  }
}

let openingDetails = false;
async function openDetails() {
  if (openingDetails || details.open || !finished.hidden) return;
  openingDetails = true;
  suspendPlayback();
  paused.hidden = true;
  const grid = h('div', { 'aria-live': 'polite' });
  try {
    const followHere = await followButton(drama.id);
    fill($('#details-body'),
      h('button', { type: 'button', class: 'sheet-close', 'aria-label': 'Закрыть', onclick: () => details.close() }, '✕'),
      h('div', { class: 'sheet-head' },
        h('span', { class: 'sheet-poster' }, poster(drama)),
        h('div', { class: 'sheet-text' },
          h('h2', { class: 'sheet-title', id: 'details-title' }, drama.title),
          h('p', { class: 'sheet-meta' },
            h('span', { class: 'age-mark' }, ageMark(drama.ageRating)), ` ${episodeCount()} · ▶ ${formatViews(drama.views)}`))),
      h('div', { class: 'actions sheet-actions' },
        h('button', {
          type: 'button', class: 'btn btn-primary', onclick: () => { details.close(); requestPlay(); },
        }, '▶ Смотреть'),
        followHere),
      drama.description ? h('p', { class: 'drama-desc' }, drama.description) : null,
      h('h3', { class: 'sheet-subtitle' }, 'Похожие сериалы'),
      grid,
    );
    details.showModal();
    renderRelated(grid);
  } catch {
    showPaused();
  } finally { openingDetails = false; }
}

$('#paused-more').addEventListener('click', openDetails);
details.addEventListener('click', (event) => {
  if (event.target === details) details.close(); // a tap on the backdrop
});
details.addEventListener('close', async () => {
  // "В мой список" may have changed in the sheet: repaint the button beside the player
  if (user) {
    follow = await followButton(drama.id).catch(() => follow);
    renderInfo(current());
  }
  if (video.paused) showPaused();
});
video.addEventListener('pause', showPaused);
const playbackAllowed = () => !leavingPage && !document.hidden &&
  Boolean(activeEpisode) && finished.hidden && !details.open && !$('#report-dialog').open;

// Invalidating the intent also cancels autoplay from delayed metadata, seeks,
// URL renewals and play promises, including a quick hide/show cycle.
function suspendPlayback() {
  playbackRevision++;
  autoplayWanted = false;
  video.pause();
}

async function requestPlay() {
  if (!playbackAllowed()) return;
  const revision = playbackRevision, attempt = ++playAttempt;
  try {
    await video.play();
    if (!playbackAllowed() || (attempt === playAttempt && revision !== playbackRevision)) video.pause();
  } catch { /* Autoplay can be rejected or interrupted by pause/load. */ }
}

video.addEventListener('play', () => {
  if (!playbackAllowed()) { suspendPlayback(); return; }
  paused.hidden = true;
  if (!startupLogged && playRequestAt === null) playRequestAt = perfNow();
});

function reportGuestWatchDelta(force = false) {
  if (user || !activeEpisode) return;
  const delta = Math.floor(engagement.played - guestReportedPlayed);
  if (delta <= 0) return;
  if (!force && delta < 10) return;
  guestReportedPlayed += delta;
  recordGuestWatch(activeEpisode.vid, delta);
  if (force) flushMetrics();
}

function stopVideo() {
  reportGuestWatchDelta(true);
  engagement = new PlaybackEngagement();
  guestReportedPlayed = 0;
  mediaAttachAt = null;
  mediaIsHls = false;
  mediaLoadLogged = false;
  playRequestAt = null;
  startupLogged = false;
  rebufferStartAt = null;
  // Detach the episode before pause/load events: their old time must never be
  // saved against the episode being opened next.
  activeEpisode = null;
  mediaReady = false;
  pendingSeek = null;
  restoring = false;
  clearTimeout(ageTimer);
  ageOverlay.hidden = true;
  clearSubtitles();
  if (hls) {
    hls.destroy();
    hls = null;
  }
  suspendPlayback();
  video.removeAttribute('src');
  video.load();
}

// .m3u8 goes through hls.js (MediaSource) wherever it is supported, without a worker (CSP); native
// HLS only as a fallback. Recent Chrome answers "maybe" to canPlayType for HLS but fails on some
// streams, so canPlayType alone is not a reliable test.
function attach(url) {
  const isHls = /\.m3u8$/i.test(new URL(url).pathname);
  mediaAttachAt = perfNow();
  mediaIsHls = isHls;
  mediaLoadLogged = false;
  startupLogged = false;
  rebufferStartAt = null;
  if (isHls && window.Hls?.isSupported()) {
    hls = new window.Hls({ enableWorker: false });
    hls.on(window.Hls.Events.ERROR, (_, data) => {
      if (data.fatal) {
        recordVideoMetric('hls_fatal', mediaAttachAt != null ? perfNow() - mediaAttachAt : 0, true);
        showError();
      }
    });
    hls.on(window.Hls.Events.AUDIO_TRACKS_UPDATED, applyAudio);
    hls.loadSource(url);
    hls.attachMedia(video);
  } else {
    video.src = url;
  }
}

function showError() {
  if (activeEpisode?.order === ep && video.currentTime > 0) recoveryPosition = video.currentTime;
  fill(playerError,
    h('p', {}, 'Не удалось воспроизвести серию. Проверьте соединение и попробуйте ещё раз.'),
    h('button', { type: 'button', class: 'btn btn-secondary', onclick: async (event) => {
      event.currentTarget.disabled = true;
      await go(ep, true, { push: false, seconds: recoveryPosition, requireFresh: true });
    } }, 'Повторить'));
  playerError.hidden = false;
}

function renderInfo(e) {
  fill(info,
    h('nav', { class: 'crumbs', 'aria-label': 'Навигация' },
      h('a', { href: '/' }, 'Главная'), ' › ',
      h('a', { href: dramaUrl(drama.id) }, drama.title), ' › ',
      h('span', {}, `Серия ${ep}`)),
    h('h1', { class: 'watch-title' }, `Серия ${ep}`),
    h('a', { class: 'watch-drama', href: dramaUrl(drama.id) }, drama.title),
    seasons.length > 1 ? seasonSwitch(seasons, drama.id) : null,
    follow ? h('div', { class: 'actions watch-actions' }, follow) : null,
    drama.description ? h('p', { class: 'drama-desc' }, drama.description) : null,
    h('h2', { class: 'watch-episodes-title' }, `Серии (${episodes.length})`),
    episodeGrid(drama.id, episodes, ep),
    h('p', { class: 'hero-note' }, h('span', { class: 'age-mark' }, ageMark(drama.ageRating)), ' Возрастная категория'),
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
  $('#report-open').disabled = !e;
  return e;
}

function show(e, autoplay, seconds = 0) {
  coinUnlock.update();
  stopVideo();
  langTools.hidden = true;
  recoveryPosition = seconds;
  finished.hidden = true;
  video.hidden = false;
  video.inert = false;
  video.removeAttribute('aria-hidden');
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
    video.inert = true;
    video.setAttribute('aria-hidden', 'true');
    // locked for this viewer: no URL was sent, nothing to play
    $('#lock-title').textContent = cfg.ENABLE_COIN_WALLET === true ? `Серия ${e.order} закрыта` : `Серия ${e.order} доступна с ВИП-доступом`;
    $('#lock-description').textContent = cfg.ENABLE_COIN_WALLET === true
      ? 'Откройте эту серию за монеты или смотрите все серии с ВИП-доступом.'
      : 'С ВИП-доступом открыты все серии всех сериалов.';
    $('#lock-buy').textContent = cfg.CHECKOUT_ENABLED === true ? 'Оформить ВИП-доступ' : 'О ВИП-доступе';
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
  activeEpisode = e;
  pendingSeek = seconds;
  lastSaved = 0;
  autoplayWanted = autoplay;
  renderLanguage(e);
  attach(e.play_url);
  applySubtitles();
}

function playWhenReady() {
  if (autoplayWanted) requestPlay();
  autoplayWanted = false;
}

// native HLS (Safari) lists the audio tracks once the metadata is in
video.addEventListener('loadedmetadata', () => {
  if (activeEpisode && !mediaLoadLogged && mediaAttachAt != null) {
    mediaLoadLogged = true;
    recordVideoMetric('media_load', perfNow() - mediaAttachAt, false);
  }
  if (activeEpisode && !hls) applyAudio();
});
video.addEventListener('loadedmetadata', () => {
  if (!activeEpisode || pendingSeek === null) return;
  const seconds = resumeSeconds(pendingSeek, video.duration);
  pendingSeek = null;
  if (seconds > 0) {
    restoring = true;
    video.currentTime = seconds;
  } else {
    mediaReady = true;
    playWhenReady();
  }
});
video.addEventListener('seeked', () => {
  if (!restoring || !activeEpisode) return;
  restoring = false;
  mediaReady = true;
  playWhenReady();
});

async function go(target, autoplay, { push = true, seconds = 0, requireFresh = false } = {}) {
  if (leavingPage || !episodes.some((x) => x.order === target)) return;
  const request = ++navigation;
  saveProgress(true);
  stopVideo();
  const playback = playbackRevision;
  ep = target;
  recoveryPosition = seconds;
  paused.hidden = true;
  if (push) history.pushState(null, '', watchUrl(drama.id, ep));
  try {
    const fresh = await loadEpisodes(drama.id); // fresh signed links
    if (request !== navigation) return;
    episodes = fresh;
  } catch {
    if (request !== navigation) return;
    if (requireFresh) {
      showError();
      return;
    }
    // keep the old list; a stale link shows the error below
  }
  if (request !== navigation) return;
  const e = current();
  renderInfo(e);
  show(e, autoplay && playback === playbackRevision && !document.hidden, seconds);
  window.scrollTo({ top: 0 });
}

function showFinished() {
  if (!finished.hidden) return;
  clearTimeout(ageTimer);
  ageOverlay.hidden = true;
  paused.hidden = true;
  playerError.hidden = true;
  video.controls = false;
  video.hidden = true;
  video.inert = true;
  finished.hidden = false;
  finished.scrollTop = 0;
  finished.focus({ preventScroll: true });
  renderRelated($('#finished-related'));
}

$('#replay').addEventListener('click', () => go(episodes[0].order, true));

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
  if (season) {
    leavePage();
    location.assign(watchUrl(season.id, 1));
  } else showFinished();
}
nextBtn.addEventListener('click', goNext);
video.addEventListener('ended', () => {
  if (!playbackAllowed() || !mediaReady || !video.ended) return;
  saveProgress(true);
  goNext();
});
video.addEventListener('error', () => {
  if (video.getAttribute('src')) {
    recordVideoMetric('playback_error', mediaAttachAt != null ? perfNow() - mediaAttachAt : 0, true);
    showError();
  }
});

// Age mark appears immediately; a play is counted only after five actual seconds.
video.addEventListener('playing', () => {
  if (!playbackAllowed()) { suspendPlayback(); return; }
  const now = perfNow();
  if (!startupLogged) {
    const base = playRequestAt ?? mediaAttachAt;
    if (base != null) recordVideoMetric(mediaIsHls ? 'startup_hls' : 'startup_mp4', now - base, false);
    startupLogged = true;
    playRequestAt = null;
  } else if (rebufferStartAt != null) {
    recordVideoMetric('rebuffer', now - rebufferStartAt, false);
    rebufferStartAt = null;
  }
  const e = activeEpisode;
  if (e && ageShown !== e.vid) { ageShown = e.vid; flashAgeMark(); }
  engagement.sample(video.currentTime, now, true, video.playbackRate || 1);
});
video.addEventListener('waiting', () => {
  if (startupLogged && !video.paused && !video.seeking && rebufferStartAt === null) {
    rebufferStartAt = perfNow();
  }
});
for (const event of ['pause', 'waiting', 'seeking', 'ratechange', 'emptied']) {
  video.addEventListener(event, () => engagement.discontinuity());
}
video.addEventListener('timeupdate', () => {
  if (!activeEpisode || !mediaReady || restoring) return;
  if (engagement.sample(video.currentTime, performance.now(),
      !video.paused && !video.seeking && !document.hidden, video.playbackRate || 1)) {
    sb.rpc('record_play', { p_episode_id: activeEpisode.vid }).then(() => {}, () => {});
  }
  reportGuestWatchDelta(false);
});
document.addEventListener('visibilitychange', () => {
  engagement.discontinuity();
  if (document.hidden) reportGuestWatchDelta(true);
});
function saveProgress(force) {
  if (!user || !drama || !activeEpisode || !mediaReady || restoring || !video.currentTime) return;
  if (!force && Date.now() - lastSaved < 10000) return;
  lastSaved = Date.now();
  const payload = {
    p_drama_id: drama.id, p_episode_number: activeEpisode.order,
    p_position_seconds: Math.floor(video.currentTime),
  };
  pendingProgress = { owner: user.id, payload };
  flushProgress();
}

// Keep only the latest unsaved position, serialize requests, and retry it when
// connectivity returns. Never transfer queued history to a different account.
async function flushProgress(retry = false) {
  if (savingProgress) {
    if (retry) retryProgress = true;
    return;
  }
  savingProgress = true;
  try {
    while (pendingProgress) {
      const item = pendingProgress;
      if ((await sessionUser())?.id === item.owner) await rpc('save_progress', item.payload);
      if (pendingProgress === item) pendingProgress = null;
    }
  } catch {
    // Retain the last position while offline; another save or online event retries it.
  } finally {
    savingProgress = false;
    if (retryProgress) { retryProgress = false; flushProgress(); }
  }
}
video.addEventListener('timeupdate', () => saveProgress(false));
video.addEventListener('pause', () => { rebufferStartAt = null; reportGuestWatchDelta(true); saveProgress(true); });

window.addEventListener('popstate', () => {
  const back = Number.parseInt(new URLSearchParams(location.search).get('ep'), 10) || 1;
  go(back, false, { push: false });
});
let refreshingAccess = false;
async function refreshLockedAccess() {
  if (refreshingAccess || leavingPage || document.hidden || !drama || !current()?.vip || $('#unlock-dialog').open) return;
  refreshingAccess = true;
  const request = navigation, owner = user?.id, order = ep, dramaId = drama.id;
  try {
    const list = await loadEpisodes(dramaId);
    if (request !== navigation || owner !== user?.id || order !== ep || $('#unlock-dialog').open) return;
    const episode = list.find(e => e.order === order);
    episodes = list;
    renderInfo(episode);
    if (episode && !episode.vip && episode.play_url) show(episode, false);
  } catch { /* Keep the locked screen; focus/online can retry without spending. */ }
  finally { refreshingAccess = false; }
}
document.addEventListener('visibilitychange', () => {
  if (document.hidden) {
    saveProgress(true);
    suspendPlayback();
  }
  else refreshLockedAccess();
});
window.addEventListener('focus', refreshLockedAccess);
function leavePage() {
  if (leavingPage) return;
  returnPosition = activeEpisode && mediaReady ? video.currentTime : recoveryPosition;
  saveProgress(true);
  leavingPage = true;
  navigation++;
  stopVideo();
}
window.addEventListener('pagehide', leavePage);
window.addEventListener('pageshow', () => {
  if (!leavingPage) return;
  leavingPage = false;
  // A page restored from the back/forward cache is ready to resume manually.
  if (drama && episodes.length) go(ep, false, { push: false, seconds: returnPosition });
  else start();
});
document.addEventListener('click', (event) => {
  const link = event.target.closest?.('a[href]');
  if (!link || event.defaultPrevented || (event.button != null && event.button !== 0) ||
      event.ctrlKey || event.metaKey || event.shiftKey || event.altKey ||
      (link.target && link.target !== '_self') || link.hasAttribute('download')) return;
  const target = new URL(link.href, location.href);
  if (!['http:', 'https:'].includes(target.protocol)) return;
  if (target.origin === location.origin && target.pathname === location.pathname &&
      target.search === location.search && target.hash) return;
  leavePage();
});
window.addEventListener('online', () => { flushProgress(true); refreshLockedAccess(); });

initEpisodeReport(() => {
  const e = current();
  return drama && e ? {
    id: e.vid, dramaId: drama.id, title: drama.title, order: e.order,
    seconds: activeEpisode?.vid === e.vid ? video.currentTime : 0,
  } : null;
}, () => { suspendPlayback(); paused.hidden = true; });

async function start() {
  if (leavingPage) return;
  const request=++navigation;
  if (!UUID.test(id)) {
    info.replaceChildren(h('p', { class: 'alert error' }, 'Сериал не найден.'));
    return;
  }
  const viewer = await sessionUser();
  if(request!==navigation)return;
  user=viewer;
  try {
    const [found, list, following, mediaPref] = await Promise.all([
      loadDrama(id),
      loadEpisodes(id),
      followButton(id),
      user && !user.is_anonymous ? rpc('get_my_media_language').catch(() => null) : Promise.resolve(null),
    ]);
    const seasonList = found ? await loadSeasons(found.seasonGroup).catch(() => []) : [];
    if(request!==navigation)return;
    if (mediaPref?.lang) savePref(LANG_KEY, mediaPref.lang);
    if (typeof mediaPref?.subtitles_on === 'boolean') savePref(SUBS_KEY, mediaPref.subtitles_on ? '1' : '0');
    drama=found; episodes=list; follow=following; seasons=seasonList;
  } catch {
    if(request!==navigation)return;
    const retry = h('button', { type: 'button', class: 'btn btn-secondary', onclick: async () => {
      retry.disabled = true;
      try { await start(); } finally { retry.disabled = false; }
    } }, 'Попробовать ещё раз');
    info.replaceChildren(h('p', { class: 'alert error' }, 'Не удалось загрузить серию. Проверьте соединение.'), retry);
    return;
  }
  if (!drama || !episodes.length) {
    info.replaceChildren(h('p', { class: 'alert error' }, 'Сериал не найден или не содержит серий.'));
    return;
  }
  const ageAllowed=await ageGate(drama);
  if(request!==navigation)return;
  if (!ageAllowed) {
    location.replace('/');
    return;
  }
  if (!current()) ep = episodes[0].order;
  let seconds = 0;
  if (user && params.get('resume') === '1') {
    const progress = await loadProgress(drama.id).catch(() => null);
    if(request!==navigation)return;
    const target = resumeTarget(progress, episodes, ep);
    ep = target.episode;
    seconds = target.seconds;
  }
  // horizontal series (orientation = 1) get a 16:9 player instead of the vertical one
  $('.watch-grid').classList.toggle('is-landscape', drama.landscape);
  history.replaceState(null, '', watchUrl(drama.id, ep, { resume: params.get('resume') === '1' }));
  const e = current();
  renderInfo(e);
  show(e, false, seconds);
}

initHeader();
sb.auth.onAuthStateChange?.((event,session) => {
  if (!['SIGNED_IN','SIGNED_OUT'].includes(event) || session?.user?.id === user?.id) return;
  navigation++; pendingProgress=null; coinUnlock.invalidate(); stopVideo();
  user=session?.user ?? null;
  setTimeout(start,0);
});
start();
