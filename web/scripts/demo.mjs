// Demo catalog for previewing the website on this machine: 15 Russian series (one in two seasons) ("[Демо] …") whose
// episodes are vertical 9:16 clips cut from open movies, served by serve.mjs at /demo-media/.
//
//   node scripts/demo.mjs media     cut the clips and posters with ffmpeg into web/demo-media/ (~35 MB)
//   node scripts/demo.mjs data      insert the series into the LOCAL Supabase database
//   node scripts/demo.mjs promote   make them stand out (banner, views, new) once nobody needs the
//                                   "[Пример]" series first (the iOS tests / App Store screenshots)
//   node scripts/demo.mjs remove    delete every "[Демо]" series (episodes go with them)
//
// LOCAL ONLY: it uses the local service_role key and refuses any API that is not on this machine.
// Video sources (CC BY 3.0, Blender Foundation, https://mango.blender.org, https://peach.blender.org):
// "Tears of Steel" and "Big Buck Bunny", read from Mux's public test streams.

import { execFileSync, execSync } from 'node:child_process';
import { existsSync, mkdirSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const MEDIA = path.join(WEB, 'demo-media');
const MEDIA_URL = process.env.DEMO_MEDIA_URL ?? 'http://127.0.0.1:8080/demo-media';
const PREFIX = '[Демо] ';

const TOS = { video: 'https://test-streams.mux.dev/tos_ismc/tos_1080p/index.m3u8', audio: 'https://test-streams.mux.dev/tos_ismc/tos_audio/index.m3u8' };
const BBB = { video: 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8' };

// start second of each 20-second clip
const CLIPS = [
  ...[26, 125, 215, 245, 315, 355, 395, 515, 555].map((start, i) => ({ id: `tos${i + 1}`, source: TOS, start })),
  ...[72, 108, 186, 326, 428, 476].map((start, i) => ({ id: `bbb${i + 1}`, source: BBB, start })),
];
const CLIP_SECONDS = 20;
const LIVE = CLIPS.filter((c) => c.id.startsWith('tos')).map((c) => c.id);
const CARTOON = CLIPS.filter((c) => c.id.startsWith('bbb')).map((c) => c.id);

// [title, description, genres, clips, episodes, season?]: a season shares its group with the others
const SERIES = [
  ['Развод с наследником', 'Она подписала документы о разводе, не зная, что её тихий муж — единственный наследник крупнейшей корпорации страны.', ['Романтика', 'Миллиардер'], LIVE, 18],
  ['Месть отвергнутой невесты', 'В день свадьбы жених ушёл к её сестре. Через три года она возвращается — с новым именем и планом.', ['Месть', 'Драма'], LIVE, 16],
  ['Второй шанс: я вернулась на десять лет назад', 'Преданная всеми, она просыпается в собственном прошлом и знает, кому нельзя верить.', ['Перерождение', 'Месть'], LIVE, 20],
  ['Тайный хозяин города', 'Охранник торгового центра, над которым все смеются, на самом деле владеет половиной города.', ['Тайная личность', 'Боевик'], LIVE, 15],
  ['Невеста по контракту', 'Год фиктивного брака ради наследства. Правило одно: не влюбляться.', ['Брак по контракту', 'Романтика'], LIVE, 14],
  ['Дочь, которую не ждали', 'Через двадцать лет богатая семья узнаёт, что их настоящая дочь выросла в детском доме.', ['Семья', 'Драма'], LIVE, 12],
  ['Последний код', 'Программистка находит в старом коде послание из будущего и понимает, что у города осталось семь дней.', ['Фантастика', 'Боевик'], LIVE, 16, { group: 'demo-posledniy-kod', number: 1 }],
  ['Последний код. Сезон 2', 'Город спасён, но послание было не последним. Теперь её ищут те, кто его отправил.', ['Фантастика', 'Боевик'], LIVE, 12, { group: 'demo-posledniy-kod', number: 2 }],
  ['Робот, который любил', 'Инженер собирает робота для опасной миссии, но тот начинает помнить то, чего не было.', ['Фантастика', 'Романтика'], LIVE, 12],
  ['Доктор из прошлого', 'Гениальный хирург погибает и просыпается стажёром в больнице, где когда-то начинал.', ['Лекарь', 'Перерождение'], LIVE, 18],
  ['Начальник влюбился в стажёрку', 'Самый строгий директор компании теряет голову из-за новенькой, которая не боится ему возражать.', ['Романтика', 'Офис'], LIVE, 14],
  ['Возвращение короля мафии', 'Он исчез на пять лет. Теперь он вернулся забрать то, что у него отняли.', ['Мафия', 'Месть'], LIVE, 20],
  ['Кролик и лесные хулиганы', 'Добродушный кролик терпит проделки трёх лесных хулиганов — до поры до времени.', ['Комедия', 'Для всей семьи'], CARTOON, 12],
  ['Белка-летяга', 'Маленькая белка мечтает летать и однажды решается на самый смелый прыжок.', ['Комедия', 'Приключения'], CARTOON, 10],
  ['Хранитель леса', 'Тихий великан встаёт на защиту лесных жителей, когда в лес приходит беда.', ['Фэнтези', 'Приключения'], CARTOON, 12],
];

// age marks (436-FZ): cartoons for everyone, one 18+ series to show the age confirmation
const AGES = {
  'Невеста по контракту': 12, 'Дочь, которую не ждали': 12, 'Последний код': 12, 'Последний код. Сезон 2': 12,
  'Робот, который любил': 12, 'Доктор из прошлого': 12, 'Возвращение короля мафии': 18,
  'Кролик и лесные хулиганы': 0, 'Белка-летяга': 0, 'Хранитель леса': 6,
};

// ------------------------------------------------------------------ media

function ffmpeg(args) {
  execFileSync('ffmpeg', ['-hide_banner', '-loglevel', 'error', '-y', ...args], { stdio: 'inherit' });
}

function media() {
  mkdirSync(MEDIA, { recursive: true });
  for (const c of CLIPS) {
    const mp4 = path.join(MEDIA, `${c.id}.mp4`);
    if (!existsSync(mp4)) {
      console.log(`clip ${c.id} (${c.start}s)`);
      const inputs = ['-ss', String(c.start), '-i', c.source.video];
      const maps = ['-map', '0:v:0'];
      if (c.source.audio) {
        inputs.push('-ss', String(c.start), '-i', c.source.audio);
        maps.push('-map', '1:a:0');
      } else {
        maps.push('-map', '0:a:0');
      }
      ffmpeg([...inputs, '-t', String(CLIP_SECONDS), ...maps,
        '-vf', 'crop=ih*9/16:ih,scale=540:960:flags=lanczos,fps=24',
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '26', '-profile:v', 'high', '-pix_fmt', 'yuv420p',
        '-c:a', 'aac', '-b:a', '96k', '-ac', '2', '-movflags', '+faststart', mp4]);
    }
    // episode cover (9:16) and series poster (3:4) from the same frame
    const frame = ['-ss', '3', '-i', mp4, '-frames:v', '1', '-q:v', '4'];
    if (!existsSync(path.join(MEDIA, `${c.id}.jpg`))) ffmpeg([...frame, path.join(MEDIA, `${c.id}.jpg`)]);
    if (!existsSync(path.join(MEDIA, `${c.id}-poster.jpg`))) {
      ffmpeg([...frame, '-vf', 'crop=iw:iw*4/3,scale=540:720', path.join(MEDIA, `${c.id}-poster.jpg`)]);
    }
  }
  console.log(`media ready in ${path.relative(process.cwd(), MEDIA)}`);
}

// ------------------------------------------------------------------ database

function localApi() {
  const env = execSync('npx supabase status -o env', {
    cwd: path.join(WEB, '..', 'backend'), encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'],
  });
  const get = (k) => env.match(new RegExp(`^${k}="?([^"\\n]*)"?$`, 'm'))?.[1];
  const url = get('API_URL');
  const key = get('SERVICE_ROLE_KEY') || get('SECRET_KEY');
  if (!url || !/^http:\/\/(127\.0\.0\.1|localhost)(:\d+)?$/.test(url)) throw new Error(`refusing a non-local API: ${url}`);
  if (!key) throw new Error('no local service_role key from `supabase status`');
  return { url, key };
}

async function rest(api, method, table, { query = '', body } = {}) {
  const res = await fetch(`${api.url}/rest/v1/${table}${query}`, {
    method,
    headers: {
      apikey: api.key, Authorization: `Bearer ${api.key}`, 'Content-Type': 'application/json', Prefer: 'return=representation',
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`${method} ${table}: ${res.status} ${text}`);
  return text ? JSON.parse(text) : null;
}

const demoFilter = `?title=like.${encodeURIComponent(`${PREFIX}*`)}`;

async function remove(api) {
  const gone = await rest(api, 'DELETE', 'dramas', { query: demoFilter });
  console.log(`removed ${gone.length} demo series`);
}

async function data(api) {
  for (const c of CLIPS) {
    if (!existsSync(path.join(MEDIA, `${c.id}.mp4`))) throw new Error('run `node scripts/demo.mjs media` first');
  }
  await remove(api);
  // ordering kept behind the "[Пример]" series (the iOS tests rely on them coming first): see `promote`
  const rows = SERIES.map(([title, description, tags, clips, , season], i) => ({
    title: PREFIX + title,
    description,
    tags,
    cover_url: `${MEDIA_URL}/${clips[i % clips.length]}-poster.jpg`,
    orientation: 0,
    free_episodes: 3 + (i % 3),
    episode_price: 10,
    sections: [],
    age_rating: AGES[title] ?? 16,
    season_group: season?.group ?? null,
    season_number: season?.number ?? null,
    is_published: true,
    sort_order: 100 + i,
    play_count: 0,
    created_at: new Date(Date.UTC(2026, 0, 1 + i)).toISOString(),
  }));
  const dramas = await rest(api, 'POST', 'dramas', { body: rows });
  const episodes = dramas.flatMap((d, i) => {
    const [, , , clips, count] = SERIES[i];
    return Array.from({ length: count }, (_, n) => {
      const clip = clips[(i + n) % clips.length];
      return {
        drama_id: d.id,
        episode_number: n + 1,
        video_url: `${MEDIA_URL}/${clip}.mp4`,
        cover_url: `${MEDIA_URL}/${clip}.jpg`,
        duration_seconds: CLIP_SECONDS,
        width: 540,
        height: 960,
      };
    });
  });
  await rest(api, 'POST', 'episodes', { body: episodes });
  console.log(`inserted ${dramas.length} demo series, ${episodes.length} episodes (media from ${MEDIA_URL})`);
}

// banner for three of them, view counts, a few "new" ones: what a lively catalog looks like
async function promote(api) {
  const dramas = await rest(api, 'GET', 'dramas', { query: `${demoFilter}&select=id,title&order=sort_order` });
  const views = [1830000, 954000, 2410000, 412000, 1270000, 86000, 640000, 233000, 1090000, 377000, 1560000, 98000, 51000, 143000];
  for (const [i, d] of dramas.entries()) {
    await rest(api, 'PATCH', 'dramas', {
      query: `?id=eq.${d.id}`,
      body: {
        sections: i < 3 ? ['banner'] : [],
        sort_order: i < 3 ? -10 + i : 10 + i,
        play_count: views[i % views.length],
        created_at: new Date(Date.now() - (i < 5 ? i + 1 : 30 + i) * 86400000).toISOString(),
      },
    });
  }
  console.log(`promoted ${dramas.length} demo series`);
}

const command = process.argv[2];
try {
  if (command === 'media') media();
  else if (command === 'data') await data(localApi());
  else if (command === 'promote') await promote(localApi());
  else if (command === 'remove') await remove(localApi());
  else {
    console.log('usage: node scripts/demo.mjs media | data | promote | remove');
    process.exitCode = 2;
  }
} catch (e) {
  console.error(e.message);
  process.exitCode = 1;
}
