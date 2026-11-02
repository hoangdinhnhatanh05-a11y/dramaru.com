import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import vm from 'node:vm';
import test from 'node:test';
import { parseHTML } from 'linkedom';
import { resumeSeconds, resumeTarget, watchUrl } from '../src/assets/js/watch-state.js';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const ID = '00000000-0000-4000-8000-000000000001';
const OTHER = '00000000-0000-4000-8000-000000000002';
const tick = async () => { for (let i = 0; i < 12; i++) await new Promise(setImmediate); };
const deferred = () => { let resolve; const promise = new Promise((r) => { resolve = r; }); return { promise, resolve }; };

// Execute the real page modules in an isolated DOM. Only media decoding and
// network responses are simulated; events, forms, links and rendering are real.
async function player(t, options = {}) {
  const { window, document } = parseHTML(`<html><body>${readFileSync(path.join(WEB, 'src/pages/watch.html'), 'utf8')}</body></html>`);
  const $ = (s) => document.querySelector(s);
  const video = $('#video');
  const calls = [];
  const state = { now: 0, time: 0, duration: 40, paused: true, ended: false };
  const row = { id: ID, title: 'Тестовый сериал', tags: ['animal', 'sex'], age_rating: 16, season_group: options.seasons ? 'series' : null, season_number: 1 };
  const episodes = [1, 2].map((order) => ({ vid: `${ID.slice(0, -1)}${order + 2}`, order, vip: false, play_url: `https://video.example.test/${order}.mp4` }));
  const env = { user: options.guest ? null : { id: 'viewer' }, hooks: {}, progress: options.progress, episodes, related: options.related ?? [] };
  const location = new URL(`http://127.0.0.1:8080${watchUrl(ID, options.episode ?? 1, { resume: options.resume })}`);
  const assigned = [];
  location.assign = (url) => assigned.push(url);
  location.replace = location.assign;
  const history = { pushState: (_, __, url) => { location.href = new URL(url, location).href; }, replaceState: (_, __, url) => { location.href = new URL(url, location).href; } };
  const client = {
    auth: { getSession: async () => ({ data: { session: env.user ? { user: env.user } : null } }) },
    from: () => {
      const query = {
        select() { return this; }, eq() { return this; }, order() { return this; },
        maybeSingle: async () => ({ data: row }),
        then: (resolve) => Promise.resolve({ data: [row, { ...row, id: OTHER, season_number: 2 }] }).then(resolve),
      };
      return query;
    },
    rpc: async (name, payload) => {
      calls.push({ name, payload });
      if (env.hooks[name]) return env.hooks[name](payload);
      const values = { get_drama_list: env.episodes, get_drama_progress: env.progress, get_related_dramas: env.related, is_favorite: false };
      return { data: values[name] ?? null };
    },
  };
  const emit = (type) => video.dispatchEvent(new window.Event(type));
  Object.defineProperties(video, {
    currentTime: { get: () => state.time, set: (v) => { state.time = v; queueMicrotask(() => emit('seeked')); } },
    duration: { get: () => state.duration }, paused: { get: () => state.paused }, ended: { get: () => state.ended },
    src: { get: () => video.getAttribute('src'), set: (v) => video.setAttribute('src', v) },
  });
  video.play = async () => { state.paused = false; state.ended = false; emit('play'); emit('playing'); };
  video.pause = () => { const wasPlaying = !state.paused; state.paused = true; if (wasPlaying) emit('pause'); };
  video.load = () => { state.time = 0; state.ended = false; };
  for (const dialog of document.querySelectorAll('dialog')) {
    dialog.showModal = () => { dialog.open = true; dialog.setAttribute('open', ''); };
    dialog.close = () => { dialog.open = false; dialog.removeAttribute('open'); dialog.dispatchEvent(new window.Event('close')); };
  }
  // Linkedom intentionally omits native form reset/select setters.
  const select = $('#report-kind');
  Object.defineProperty(select, 'value', { writable: true, value: 'playback' });
  $('#report-form').reset = () => { select.value = 'playback'; $('#report-description').value = ''; };
  window.SITE_CONFIG = { APP_NAME: 'DramaRU', SUPABASE_URL: '', SUPABASE_ANON_KEY: '' };
  window.supabase = { createClient: () => client };
  window.scrollTo = () => {};
  const timers = new Set();
  const context = vm.createContext({ window, document, Node: window.Node, location, history,
    localStorage: { getItem: () => null }, URL, URLSearchParams, console, performance: { now: () => state.now },
    setTimeout: (fn, ms) => { const timer = setTimeout(fn, ms); timers.add(timer); return timer; }, clearTimeout,
  });
  t.after(() => { timers.forEach(clearTimeout); });
  const modules = new Map();
  function moduleAt(filename) {
    if (!modules.has(filename)) modules.set(filename, new vm.SourceTextModule(readFileSync(filename, 'utf8'), { context, identifier: filename }));
    return modules.get(filename);
  }
  const entry = moduleAt(path.join(WEB, 'src/assets/js/watch.js'));
  await entry.link((specifier, ref) => moduleAt(path.resolve(path.dirname(ref.identifier), specifier)));
  await entry.evaluate();
  await tick();
  const click = async (s) => { $(s).click(); await tick(); };
  return { $, video, state, env, calls, location, assigned, click, emit,
    online: async () => { window.dispatchEvent(new window.Event('online')); await tick(); },
    metadata: async () => { emit('loadedmetadata'); await tick(); },
    end: async () => { state.time = state.duration; state.ended = true; state.paused = true; emit('ended'); await tick(); },
    submit: async () => { $('#report-form').dispatchEvent(new window.Event('submit', { cancelable: true })); await tick(); },
    setKind: (value) => { select.value = value; select.dispatchEvent(new window.Event('change')); },
  };
}

test('resume bounds and links distinguish continue from an explicit episode choice', () => {
  assert.match(watchUrl(ID, 1, { resume: true }), /ep=1&resume=1$/);
  assert.doesNotMatch(watchUrl(ID, 1), /resume/);
  assert.deepEqual(resumeTarget({ episode_number: 2, position_seconds: 17 }, [{ order: 1 }, { order: 2 }]), { episode: 2, seconds: 17 });
  assert.deepEqual(resumeTarget({ episode_number: 8, position_seconds: 17 }, [{ order: 1 }]), { episode: 1, seconds: 0 });
  assert.equal(resumeSeconds(40, 40), 0);
  assert.equal(resumeSeconds(-5, 40), 0);
  assert.equal(resumeSeconds(Infinity, 40), 0);
});

test('continue resumes the latest saved episode and second without saving zero during loading', async (t) => {
  const p = await player(t, { resume: true, progress: { episode_number: 2, position_seconds: 17 } });
  assert.match(p.$('#video').src, /2\.mp4$/);
  await p.metadata();
  assert.equal(p.video.currentTime, 17);
  assert.equal(p.calls.filter((x) => x.name === 'save_progress').length, 0);
  await p.video.play(); p.state.time = 20; p.video.pause(); await tick();
  assert.equal(p.calls.find((x) => x.name === 'save_progress').payload.p_episode_number, 2);
  assert.equal(p.calls.find((x) => x.name === 'save_progress').payload.p_position_seconds, 20);
});

test('explicit episode opens at the start; changing episodes saves the old position against the old episode', async (t) => {
  const p = await player(t, { progress: { episode_number: 2, position_seconds: 17 } });
  await p.metadata(); await p.video.play(); p.state.time = 12;
  await p.click('#next');
  const saves = p.calls.filter((x) => x.name === 'save_progress');
  assert.ok(saves.length);
  assert.ok(saves.every((x) => x.payload.p_episode_number === 1 && x.payload.p_position_seconds === 12));
  assert.equal(p.video.currentTime, 0);
  assert.equal(p.calls.filter((x) => x.name === 'get_drama_progress').length, 0);
});

test('a slow earlier episode request cannot replace the latest navigation', async (t) => {
  const p = await player(t); await p.metadata();
  const pending = deferred(); let n = 0;
  p.env.hooks.get_drama_list = () => ++n === 1 ? pending.promise : { data: p.env.episodes };
  await p.click('#next'); await p.click('#prev');
  assert.match(p.video.src, /1\.mp4$/);
  pending.resolve({ data: p.env.episodes }); await tick();
  assert.match(p.video.src, /1\.mp4$/);
});

test('last episode shows completion, age-filtered recommendations and a working replay', async (t) => {
  const p = await player(t, { episode: 2, related: [{ drama_id: OTHER, drama_title: 'Другой сериал', age_rating: 16 }] });
  await p.metadata(); await p.end();
  assert.equal(p.$('#finished').hidden, false);
  assert.equal(p.video.hidden, true);
  assert.match(p.$('#finished-related .dcard').href, new RegExp(OTHER));
  assert.equal(p.calls.find((x) => x.name === 'get_related_dramas').payload.p_include_adult, false);
  assert.equal(p.calls.filter((x) => x.name === 'get_related_dramas').length, 1);
  assert.equal(p.calls.some((x) => x.name === 'get_drama_catalog'), false);
  await p.click('#replay'); await p.metadata();
  assert.equal(p.$('#finished').hidden, true);
  assert.equal(p.video.hidden, false);
  assert.equal(p.video.currentTime, 0);
  assert.match(p.video.src, /1\.mp4$/);
  assert.equal(p.state.paused, false);
});

test('related failures can be retried; an empty catalog still offers replay', async (t) => {
  const p = await player(t, { episode: 2 }); await p.metadata();
  p.env.hooks.get_related_dramas = () => ({ error: { message: 'offline' } });
  await p.end(); assert.ok(p.$('#finished-related button'));
  delete p.env.hooks.get_related_dramas;
  await p.click('#finished-related button');
  assert.match(p.$('#finished-related').textContent, /скоро появятся/);
  assert.equal(p.$('#replay').hidden, false);
});

test('a following season keeps its existing navigation instead of showing completion', async (t) => {
  const p = await player(t, { episode: 2, seasons: true }); await p.metadata(); await p.end();
  assert.deepEqual(p.assigned, [watchUrl(OTHER, 1)]);
  assert.equal(p.$('#finished').hidden, true);
});

test('report captures the episode and playback time, pauses playback and prevents duplicate submissions', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play(); p.state.time = 12.8;
  await p.click('#report-open'); assert.equal(p.state.paused, true);
  p.setKind('audio'); p.$('#report-description').value = '  Нет звука  ';
  const pending = deferred(); p.env.hooks.submit_episode_report = () => pending.promise;
  await p.submit(); await p.submit();
  const reports = p.calls.filter((x) => x.name === 'submit_episode_report');
  assert.equal(reports.length, 1);
  assert.equal(reports[0].payload.p_episode_id, p.env.episodes[0].vid);
  assert.equal(reports[0].payload.p_position_seconds, 12);
  assert.equal(reports[0].payload.p_description, 'Нет звука');
  assert.equal(reports[0].payload.p_platform, 'web');
  pending.resolve({ data: 'report-id' }); await tick();
  assert.equal(p.$('#report-dialog').open, false);
  assert.equal(p.$('#report-status').hidden, false);
  assert.equal(p.state.paused, true);
});

test('report validation, account changes and network errors do not claim success', async (t) => {
  const p = await player(t); await p.click('#report-open'); p.setKind('other');
  p.$('#report-description').value = '   '; await p.submit();
  assert.equal(p.calls.filter((x) => x.name === 'submit_episode_report').length, 0);
  assert.match(p.$('#report-error').textContent, /Опишите/);
  p.$('#report-description').value = 'Проблема'; p.env.user = { id: 'other-viewer' }; await p.submit();
  assert.equal(p.calls.filter((x) => x.name === 'submit_episode_report').length, 0);
  p.env.user = { id: 'viewer' };
  p.env.hooks.submit_episode_report = () => ({ error: { message: 'offline' } }); await p.submit();
  assert.match(p.$('#report-error').textContent, /Не удалось/);
  assert.equal(p.$('#report-submit').disabled, false);
  assert.equal(p.$('#report-status').hidden, true);
});

test('guest report asks for login; tags are absent from player and details cards', async (t) => {
  const p = await player(t, { guest: true }); await p.click('#report-open');
  assert.equal(p.$('#report-guest').hidden, false);
  assert.equal(p.$('#report-form').hidden, true);
  assert.match(p.$('#report-login').href, /^\/login\/\?next=/);
  await p.click('#report-close'); await p.metadata(); await p.video.play(); p.state.time = 10; p.video.pause();
  assert.equal(p.$('#paused-meta').textContent, 'Серия 1 из 2');
  await p.click('#paused-more');
  assert.equal(p.$('#details').open, true);
  for (const selector of ['#info', '#details-body', '#paused']) assert.doesNotMatch(p.$(selector).textContent, /animal|sex/);
});

test('video retry obtains a fresh signed source and retains position across failed retries', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play(); p.state.time = 14;
  p.emit('error');
  assert.ok(p.$('#player-error button'), 'a failed video needs an in-place retry');
  p.env.hooks.get_drama_list = () => ({ error: { message: 'offline' } });
  await p.click('#player-error button');
  assert.equal(p.$('#player-error').hidden, false);
  delete p.env.hooks.get_drama_list;
  p.env.episodes[0].play_url = 'https://video.example.test/1-fresh.mp4';
  await p.click('#player-error button'); await p.metadata();
  assert.match(p.video.src, /1-fresh\.mp4$/);
  assert.equal(p.video.currentTime, 14);
  assert.equal(p.$('#player-error').hidden, true);
});

test('a failed progress save is retried on reconnection even while the video stays paused', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play();
  p.env.hooks.save_progress = () => ({ error: { message: 'offline' } });
  p.state.time = 19; p.video.pause(); await tick();
  delete p.env.hooks.save_progress;
  await p.online();
  const saves = p.calls.filter((x) => x.name === 'save_progress');
  assert.equal(saves.length, 2);
  assert.equal(saves[1].payload.p_position_seconds, 19);
  assert.equal(p.state.paused, true);
});

test('reconnection cannot save an old account’s queued progress to another viewer', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play();
  p.env.hooks.save_progress = () => ({ error: { message: 'offline' } });
  p.state.time = 19; p.video.pause(); await tick();
  p.env.user = { id: 'another-viewer' }; delete p.env.hooks.save_progress;
  await p.online();
  assert.equal(p.calls.filter((x) => x.name === 'save_progress').length, 1);
});


test('real player module records only after five played seconds, not on playing or seeking', async (t) => {
  const p = await player(t, { episode: 2 });
  await p.metadata();
  await p.video.play();
  const plays = () => p.calls.filter((call) => call.name === 'record_play');
  assert.equal(plays().length, 0);
  p.state.time = 60; p.state.now = 100; p.emit('seeking'); p.emit('seeked'); p.emit('timeupdate');
  assert.equal(plays().length, 0);
  for (let i = 1; i <= 20; i++) {
    p.state.time = 60 + i / 4; p.state.now = 100 + i * 250; p.emit('timeupdate');
  }
  await tick();
  assert.equal(plays().length, 1);
  p.state.time = 66; p.state.now = 6100; p.emit('timeupdate'); await tick();
  assert.equal(plays().length, 1);
  await p.end();
  assert.equal(p.calls.filter((call) => call.name === 'get_related_dramas').length, 1);
  assert.equal(p.calls.some((call) => call.name === 'get_drama_catalog'), false);
});
