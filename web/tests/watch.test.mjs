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
  const state = { now: 0, time: 0, duration: 40, paused: true, ended: false, playCalls: 0 };
  const row = { id: ID, title: 'Тестовый сериал', tags: ['animal', 'sex'], age_rating: 16, season_group: options.seasons ? 'series' : null, season_number: 1 };
  const episodes = [1, 2].map((order) => ({ vid: `${ID.slice(0, -1)}${order + 2}`, order, vip: false, play_url: `https://video.example.test/${order}.mp4`, ...(options.episodeExtras ?? {}) }));
  if(options.locked) episodes[1]={...episodes[1],vip:true,play_url:null};
  const env = { user: options.guest ? null : { id: 'viewer' }, hooks: options.hooks ?? {}, progress: options.progress, episodes, related: options.related ?? [] };
  const hlsInstances = [];
  if (options.hls) {
    episodes.forEach(e => { e.play_url = e.play_url.replace('.mp4', '.m3u8'); });
    window.Hls = class {
      static isSupported() { return true; }
      static Events = { ERROR: 'error' };
      constructor() { this.destroyed = false; this.audioTracks = []; hlsInstances.push(this); }
      on() {}
      loadSource(url) { this.url = url; }
      attachMedia() {}
      destroy() { this.destroyed = true; }
    };
  }
  const location = new URL(`http://127.0.0.1:8080${watchUrl(ID, options.episode ?? 1, { resume: options.resume })}`);
  const assigned = [];
  location.assign = (url) => assigned.push(url);
  location.replace = location.assign;
  const history = { pushState: (_, __, url) => { location.href = new URL(url, location).href; }, replaceState: (_, __, url) => { location.href = new URL(url, location).href; } };
  const client = {
    auth: { getSession: async () => ({ data: { session: env.user ? { user: env.user,access_token:'token-'+env.user.id } : null } }),
      getUser:async()=>({data:{user:env.user}}) },
    from: () => {
      const query = {
        select() { return this; }, eq() { return this; }, order() { return this; },
        maybeSingle: async () => ({ data: row }),
        then: (resolve) => Promise.resolve({ data: [row, { ...row, id: OTHER, season_number: 2 }] }).then(resolve),
      };
      return query;
    },
    rpc: (name, payload) => {
      const call={name,payload,headers:{}};
      return {setHeader(key,value){call.headers[key]=value;return this;},abortSignal(){return this;},then(resolve,reject){
        calls.push(call);
        const values = { get_drama_list: env.episodes, get_drama_progress: env.progress, get_related_dramas: env.related, is_favorite: false,
          get_unlock_quote:{episode_price:10,all_price:10,coins:100,locked_count:1} };
        return Promise.resolve().then(()=>env.hooks[name]?env.hooks[name](payload):{data:values[name]??null}).then(resolve,reject);
      }};
    },
  };
  const emit = (type) => video.dispatchEvent(new window.Event(type));
  Object.defineProperties(video, {
    currentTime: { get: () => state.time, set: (v) => { state.time = v; queueMicrotask(() => emit('seeked')); } },
    duration: { get: () => state.duration }, paused: { get: () => state.paused }, ended: { get: () => state.ended },
    src: { get: () => video.getAttribute('src'), set: (v) => video.setAttribute('src', v) },
  });
  video.play = async () => {
    state.playCalls++;
    await env.playGate?.promise;
    state.paused = false; state.ended = false; emit('play'); emit('playing');
  };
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
  window.SITE_CONFIG = { APP_NAME: 'DramaRU', SUPABASE_URL: '', SUPABASE_ANON_KEY: '',
    ENABLE_COIN_WALLET:!!options.coins,ENABLE_DAILY_REWARDS:!!options.coins };
  window.supabase = { createClient: () => client };
  window.scrollTo = () => {};
  const timers = new Set();
  const storage = new Map();
  const context = vm.createContext({ window, document, Node: window.Node, location, history,
    localStorage: { getItem: (k) => storage.get(k) ?? null, setItem: (k, v) => storage.set(k, String(v)) }, URL, URLSearchParams, console, AbortController,
    performance: { now: () => state.now },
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
  return { $, video, state, env, calls, location, assigned, click, emit, hlsInstances, storage,
    visibility: async (hidden) => {
      Object.defineProperty(document, 'hidden', {value: hidden, configurable: true});
      document.dispatchEvent(new window.Event('visibilitychange')); await tick();
    },
    pagehide: async () => { window.dispatchEvent(new window.Event('pagehide')); await tick(); },
    pageshow: async () => { window.dispatchEvent(new window.Event('pageshow')); await tick(); },
    online: async () => { window.dispatchEvent(new window.Event('online')); await tick(); },
    focus: async () => { window.dispatchEvent(new window.Event('focus')); await tick(); },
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
  assert.match(p.$('#finished-related').textContent, /не найдены/);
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

test('coin opening displays a quote, requires confirmation and prevents duplicate spends',async(t)=>{
  const p=await player(t,{episode:2,locked:true,coins:true});
  await p.click('#unlock-open');assert.equal(p.$('#unlock-dialog').open,true);
  assert.match(p.$('#unlock-single').textContent,/10/);
  assert.equal(p.calls.filter(c=>c.name==='unlock_episodes_checked').length,0);
  const gate=deferred();p.env.hooks.unlock_episodes_checked=()=>gate.promise;
  await p.click('#unlock-single');await p.click('#unlock-single');
  const spend=p.calls.filter(c=>c.name==='unlock_episodes_checked');assert.equal(spend.length,1);
  assert.equal(spend[0].payload.p_max_cost,10);assert.equal(spend[0].headers.Authorization,'Bearer token-viewer');
  p.env.episodes[1]={...p.env.episodes[1],vip:false,play_url:'https://video.example.test/opened.mp4'};
  gate.resolve({data:{spent:10,coins:90}});await tick();
  assert.equal(p.$('#lock').hidden,true);assert.match(p.video.src,/opened.mp4/);
});
test('insufficient coins and guests cannot submit an unlock',async(t)=>{
  const p=await player(t,{episode:2,locked:true,coins:true});
  p.env.hooks.get_unlock_quote=()=>({data:{episode_price:10,all_price:10,coins:0,locked_count:1}});
  await p.click('#unlock-open');assert.equal(p.$('#unlock-single').disabled,true);
  await p.click('#unlock-single');assert.equal(p.calls.filter(c=>c.name==='unlock_episodes_checked').length,0);
  assert.equal(p.$('#unlock-reward').hidden,false);
  const guest=await player(t,{episode:2,locked:true,coins:true,guest:true});await guest.click('#unlock-open');
  assert.match(guest.assigned[0],/^\/login\//);
});
test('a changed price requires a new quote and another deliberate confirmation',async(t)=>{
  const p=await player(t,{episode:2,locked:true,coins:true});await p.click('#unlock-open');
  p.env.hooks.unlock_episodes_checked=()=>({error:{message:'PRICE_CHANGED'}});
  await p.click('#unlock-single');assert.match(p.$('#unlock-message').textContent,/Стоимость изменилась/);
  p.env.hooks.get_unlock_quote=()=>({data:{episode_price:15,all_price:15,coins:100,locked_count:1}});
  await p.click('#unlock-retry');assert.match(p.$('#unlock-single').textContent,/15/);
  assert.equal(p.calls.filter(c=>c.name==='unlock_episodes_checked').length,1);
});
test('switching accounts after opening the quote cancels the debit',async(t)=>{
  const p=await player(t,{episode:2,locked:true,coins:true});await p.click('#unlock-open');
  p.env.user={id:'another-viewer'};await p.click('#unlock-single');
  assert.equal(p.calls.filter(c=>c.name==='unlock_episodes_checked').length,0);
  assert.equal(p.$('#unlock-dialog').open,false);
});
test('a lost unlock response checks server access without spending again',async(t)=>{
  const p=await player(t,{episode:2,locked:true,coins:true});await p.click('#unlock-open');
  p.env.hooks.unlock_episodes_checked=()=>{
    p.env.episodes[1]={...p.env.episodes[1],vip:false,play_url:'https://video.example.test/confirmed.mp4'};
    return {error:{message:'connection lost'}};
  };
  await p.click('#unlock-single');await p.click('#unlock-retry');
  assert.equal(p.calls.filter(c=>c.name==='unlock_episodes_checked').length,1);
  assert.match(p.video.src,/confirmed.mp4/);
});

test('unlock all sends the quoted set of episodes and the bulk maximum price',async(t)=>{
  const p=await player(t,{episode:2,locked:true,coins:true});
  p.env.episodes.push(...[3,4].map(order=>({vid:`episode-${order}`,order,vip:true,play_url:null})));
  p.env.hooks.get_unlock_quote=()=>({data:{episode_price:10,all_price:25,coins:100,locked_count:3}});
  p.env.hooks.unlock_episodes_checked=()=>{
    p.env.episodes=p.env.episodes.map(e=>({...e,vip:false,play_url:`https://video.example.test/${e.order}.mp4`}));
    return {data:{coins:75,spent:25}};
  };
  await p.click('#unlock-open');assert.equal(p.$('#unlock-all').hidden,false);
  await p.click('#unlock-all');
  const request=p.calls.find(c=>c.name==='unlock_episodes_checked');
  assert.equal(request.payload.p_max_cost,25);assert.equal(request.payload.p_episode_ids.length,3);
  assert.equal(p.$('#lock').hidden,true);
});

test('returning to a locked episode picks up access granted elsewhere without another debit', async (t) => {
  const p = await player(t, {episode: 2, locked: true, coins: true});
  assert.equal(p.$('#lock').hidden, false);
  p.env.episodes = p.env.episodes.map(e => ({...e, vip: false, play_url: `https://video.example.test/${e.order}.mp4`}));
  await p.focus();
  assert.equal(p.$('#lock').hidden, true);
  assert.match(p.video.src, /2\.mp4$/);
  assert.equal(p.calls.some(c => c.name.startsWith('unlock_episodes')), false);
  assert.equal(p.state.paused, true);
});

test('access refresh waits while the viewer is confirming a coin quote', async (t) => {
  const p = await player(t, {episode: 2, locked: true, coins: true});
  await p.click('#unlock-open');
  const before = p.calls.length;
  await p.focus();
  assert.equal(p.calls.length, before);
  assert.equal(p.$('#unlock-dialog').open, true);
});

test('VIP remains an alternative when a viewer cannot afford the coin quote', async (t) => {
  const p = await player(t, {episode: 2, locked: true, coins: true});
  p.env.hooks.get_unlock_quote = () => ({data: {episode_price: 10, all_price: 10, coins: 0, locked_count: 1}});
  await p.click('#unlock-open');
  assert.equal(p.$('#unlock-single').disabled, true);
  assert.equal(p.$('#unlock-vip').getAttribute('href'), '/vip/');
  assert.equal(p.$('#unlock-vip').hasAttribute('hidden'), false);
  await p.click('#unlock-vip');
  assert.equal(p.calls.some(c => c.name.startsWith('unlock_episodes')), false);
});

test('hiding a playing tab stops audio; showing it does not autoplay', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play();
  p.state.time = 12;
  await p.visibility(true);
  assert.equal(p.state.paused, true);
  assert.ok(p.calls.some(c => c.name === 'save_progress' && c.payload.p_position_seconds === 12));
  await p.visibility(false);
  assert.equal(p.state.paused, true);
  await p.video.play();
  assert.equal(p.state.paused, false, 'manual playback still works after returning');
});

test('late play completion cannot restart audio after a quick hide/show cycle', async (t) => {
  const p = await player(t);
  await p.click('#next');
  p.env.playGate = deferred();
  await p.metadata();
  assert.equal(p.state.playCalls, 1);
  await p.visibility(true); await p.visibility(false);
  p.env.playGate.resolve(); await tick();
  assert.equal(p.state.paused, true);
});

test('a new explicit play is not cancelled by an older play promise', async (t) => {
  const p = await player(t);
  await p.click('#next');
  const old = p.env.playGate = deferred();
  await p.metadata();
  await p.visibility(true); await p.visibility(false);
  p.env.playGate = null;
  await p.click('#prev'); await p.metadata();
  assert.equal(p.state.paused, false);
  old.resolve(); await tick();
  assert.equal(p.state.paused, false);
  await p.visibility(true);
  assert.equal(p.state.paused, true);
});

test('delayed episode fetch after leaving and returning cannot autoplay', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play();
  const request = deferred();
  p.env.hooks.get_drama_list = () => request.promise;
  await p.click('#next');
  await p.visibility(true); await p.visibility(false);
  request.resolve({data: p.env.episodes}); await tick();
  await p.metadata();
  assert.match(p.video.src, /2\.mp4$/);
  assert.equal(p.state.paused, true);
  assert.equal(p.state.playCalls, 1);
});

test('late metadata and seek events after hiding never autoplay', async (t) => {
  const p = await player(t);
  await p.click('#next');
  await p.visibility(true); await p.visibility(false);
  await p.metadata(); p.emit('seeked'); await tick();
  assert.equal(p.state.playCalls, 0);
  assert.equal(p.state.paused, true);
});

test('pagehide detaches media and discards an in-flight episode request', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play();
  const request = deferred();
  p.env.hooks.get_drama_list = () => request.promise;
  await p.click('#next'); await p.pagehide();
  request.resolve({data: p.env.episodes}); await tick();
  await p.metadata();
  assert.equal(p.video.getAttribute('src'), null);
  assert.equal(p.state.paused, true);
});

test('pagehide destroys HLS; back/forward restoration preserves position without autoplay', async (t) => {
  const p = await player(t, {hls: true}); await p.metadata(); await p.video.play();
  p.state.time = 17;
  await p.pagehide();
  assert.equal(p.state.paused, true);
  assert.ok(p.hlsInstances.every(hls => hls.destroyed));
  await p.pageshow(); await p.metadata();
  assert.equal(p.video.currentTime, 17);
  assert.equal(p.state.paused, true);
  assert.equal(p.hlsInstances.filter(hls => !hls.destroyed).length, 1);
  await p.video.play();
  assert.equal(p.state.paused, false);
});

test('following a navigation link stops audio before the next page loads', async (t) => {
  const p = await player(t); await p.metadata(); await p.video.play();
  await p.click('.crumbs a');
  assert.equal(p.state.paused, true);
  assert.equal(p.video.getAttribute('src'), null);
});

test('rapid episode changes and tab switches always finish silent when hidden', async (t) => {
  const p = await player(t); await p.metadata();
  for (let i = 0; i < 20; i++) {
    await p.visibility(false);
    await p.click(i % 2 ? '#prev' : '#next');
    await p.metadata();
    assert.equal(p.state.paused, false);
    await p.visibility(true);
    assert.equal(p.state.paused, true);
  }
  await p.video.play();
  assert.equal(p.state.paused, true, 'even a late native play event is stopped while hidden');
});

test('account media language loads audio and subtitle preferences from DB and saves changes', async (t) => {
  const p = await player(t, {
    hls: true,
    episodeExtras: {
      audio_tracks: [
        { lang: 'ru', hls_lang: 'ru', name: 'Русский', default: true },
        { lang: 'en', hls_lang: 'en', name: 'English', default: false },
      ],
      subtitles: [
        { lang: 'ru', name: 'Русский', url: 'https://api.example.test/sub-ru.vtt' },
        { lang: 'en', name: 'English', url: 'https://api.example.test/sub-en.vtt' },
      ],
    },
    hooks: {
      get_my_media_language: () => ({ data: { lang: 'en', subtitle_lang: 'ru', subtitles_on: true, registered: true } }),
    },
  });
  assert.ok(p.calls.some((c) => c.name === 'get_my_media_language'));
  assert.equal(p.storage.get('media_audio_lang.viewer'), 'en');
  assert.equal(p.storage.get('media_subtitle_lang.viewer'), 'ru');
  assert.equal(p.storage.has('media_subtitles_on.viewer'), false);

  const langSelect = p.$('#audio-lang');
  Object.defineProperty(langSelect, 'value', { writable: true, value: 'ru' });
  langSelect.dispatchEvent(new p.video.ownerDocument.defaultView.Event('change'));
  await new Promise(setImmediate);
  const saved = p.calls.find((c) => c.name === 'set_my_media_language');
  assert.equal(saved?.payload?.p_lang, 'ru');
  assert.equal(saved?.payload?.p_subtitle_lang, null);
  assert.equal('p_subtitles_on' in (saved?.payload ?? {}), false);
  assert.equal(p.storage.get('media_audio_lang.viewer'), 'ru');
  assert.equal(p.storage.get('media_subtitle_lang.viewer'), 'ru');
});

test('subtitle language picker shows with 2+ subtitles, saves independently, and ignores key c', async (t) => {
  const p = await player(t, {
    hls: true,
    episodeExtras: {
      audio_tracks: [
        { lang: 'ru', hls_lang: 'ru', name: 'Русский', default: true },
      ],
      subtitles: [
        { lang: 'ru', name: 'Русский', url: 'https://api.example.test/sub-ru.vtt' },
        { lang: 'en', name: 'English', url: 'https://api.example.test/sub-en.vtt' },
      ],
    },
    hooks: {
      get_my_media_language: () => ({ data: { lang: 'ru', subtitle_lang: 'ru', subtitles_on: true, registered: true } }),
    },
  });

  assert.equal(p.$('#lang-tools').hidden, false);
  assert.equal(p.$('#audio-lang-row').hidden, true);
  assert.equal(p.$('#subtitle-lang-row').hidden, false);

  const subSelect = p.$('#subtitle-lang');
  const optionValues = [...subSelect.querySelectorAll('option')].map((o) => o.getAttribute('value'));
  assert.deepEqual(optionValues, ['ru', 'en']);

  Object.defineProperty(subSelect, 'value', { writable: true, value: 'en' });
  subSelect.dispatchEvent(new p.video.ownerDocument.defaultView.Event('change'));
  await new Promise(setImmediate);

  const saves = p.calls.filter((c) => c.name === 'set_my_media_language');
  assert.equal(saves.length, 1);
  assert.equal(saves[0].payload.p_lang, null);
  assert.equal(saves[0].payload.p_subtitle_lang, 'en');
  assert.equal(p.storage.get('media_subtitle_lang.viewer'), 'en');
  assert.equal(p.storage.get('media_audio_lang.viewer'), 'ru');

  // Pressing "c" no longer toggles subtitles off or emits any RPC
  const ev = new p.video.ownerDocument.defaultView.Event('keydown');
  ev.key = 'c';
  p.video.ownerDocument.dispatchEvent(ev);
  await new Promise(setImmediate);
  assert.equal(p.calls.filter((c) => c.name === 'set_my_media_language').length, 1);
  assert.equal(p.storage.has('media_subtitles_on.viewer'), false);
});
