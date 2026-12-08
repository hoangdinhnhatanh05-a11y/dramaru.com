// media-sync: đưa phim lồng tiếng từ kho nguồn trong bucket lên app.
//
// Nguồn (pipeline lồng tiếng ghi vào bucket video):
//   <SRC_PREFIX><Tên_Phim>/<NN>/video.mp4            video gốc (tiếng = tiếng nền, không giọng)
//                              background.wav        tiếng nền
//                              <lang>/voice.wav      giọng của ngôn ngữ (ru, en, ...; "original" = giọng gốc)
//                              <lang>/sub.srt        phụ đề của ngôn ngữ đó
//                              metadata.json         status = "done" khi tập xử lý xong
//
// Đích, mỗi tập một thư mục mới cho mỗi lần xử lý (CDN giữ file cũ tới 30 ngày):
//   <OUT_PREFIX><slug>/<NNN>/<mã>/video.mp4          video không tiếng, fMP4 cho HLS
//                                audio-<lang>.mp4    tiếng nền + giọng <lang>, AAC
// Playlist và phụ đề (WebVTT) lưu trong database (episode_media), Edge Function "hls" phát.
// Ảnh bìa tập/poster lên bucket ảnh công khai.
//
//   node sync.mjs                 xử lý mọi tập mới/đổi
//   node sync.mjs --dry-run       chỉ in việc sẽ làm
//   node sync.mjs --only <Phim>   chỉ một phim (tên thư mục nguồn)
//   node sync.mjs --limit 5       tối đa 5 tập lần này
//   node sync.mjs --force         xử lý lại cả tập đã đồng bộ
//
// Biến môi trường: xem deploy/media-sync/README.md.

import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { createReadStream, createWriteStream, readFileSync, existsSync } from 'node:fs';
import { mkdir, mkdtemp, readFile, rm, stat, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pipeline } from 'node:stream/promises';
import { GetObjectCommand, ListObjectsV2Command, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { createClient } from '@supabase/supabase-js';

// đổi khi đổi cách đóng gói: mọi tập sẽ được xử lý lại ở lần chạy sau
// hls-v2: tiếng nền 30% (backgroundVolume) để giọng lồng tiếng rõ hơn, chuẩn hoá -16 LUFS
export const PIPELINE_VERSION = 'hls-v2';

export const LANG_NAMES = {
  ru: 'Русский', en: 'English', zh: '中文', vi: 'Tiếng Việt', es: 'Español', pt: 'Português',
  de: 'Deutsch', fr: 'Français', it: 'Italiano', tr: 'Türkçe', ar: 'العربية', id: 'Bahasa Indonesia',
  th: 'ไทย', ko: '한국어', ja: '日本語', kk: 'Қазақша', uz: 'Oʻzbekcha', uk: 'Українська',
  original: 'Оригинал',
};

const SAFE_SEGMENT = /^[A-Za-z0-9_-][A-Za-z0-9._-]*$/;
const LANG = /^[a-z0-9_-]{1,24}$/;

// ---------------------------------------------------------------- cấu hình

/** Đọc file KEY=VALUE (chỉ những khoá cần), không đưa cả file vào môi trường. */
function loadEnvFile(path, keys) {
  if (!path || !existsSync(path)) return {};
  const out = {};
  for (const line of readFileSync(path, 'utf8').split(/\r?\n/)) {
    const m = /^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)\s*$/.exec(line);
    if (!m || !keys.includes(m[1])) continue;
    out[m[1]] = m[2].replace(/^(['"])(.*)\1$/, '$2');
  }
  return out;
}

export function loadConfig(env = process.env) {
  const fileKeys = ['YC_SYNC_KEY_ID', 'YC_SYNC_SECRET', 'YC_S3_KEY_ID', 'YC_S3_SECRET', 'YC_BUCKET',
    'YC_COVERS_BUCKET', 'YC_COVERS_BASE_URL'];
  const e = { ...loadEnvFile(env.SYNC_ENV_FILE, fileKeys), ...env };
  const cfg = {
    endpoint: e.YC_S3_ENDPOINT || 'https://storage.yandexcloud.net',
    region: e.YC_S3_REGION || 'ru-central1',
    // bucket video: liệt kê, đọc nguồn và ghi kết quả (khoá YC_SYNC_*)
    bucket: e.MEDIA_SYNC_BUCKET || e.YC_BUCKET || 'dramaru-video',
    syncKey: e.YC_SYNC_KEY_ID, syncSecret: e.YC_SYNC_SECRET,
    // bucket ảnh bìa công khai (khoá YC_S3_*, khoá sync không ghi được bucket này)
    coversBucket: e.YC_COVERS_BUCKET || '',
    coversBaseUrl: (e.YC_COVERS_BASE_URL || '').replace(/\/+$/, ''),
    coversKey: e.YC_S3_KEY_ID, coversSecret: e.YC_S3_SECRET,
    supabaseUrl: e.SUPABASE_URL, serviceKey: e.SUPABASE_SERVICE_ROLE_KEY,
    srcPrefix: (e.MEDIA_SYNC_SRC_PREFIX || 'drive/xiaohongshu/out/').replace(/\/*$/, '/'),
    sourceName: e.MEDIA_SYNC_SOURCE || 'xiaohongshu',
    outPrefix: (e.MEDIA_SYNC_OUT_PREFIX || 'videos/').replace(/\/*$/, '/'),
    defaultLang: e.MEDIA_SYNC_DEFAULT_LANG || 'ru',
    // mã ngôn ngữ (BCP 47) của giọng gốc, ghi vào LANGUAGE của track "original"
    originalLang: e.MEDIA_SYNC_ORIGINAL_LANG || 'zh',
    includeOriginal: (e.MEDIA_SYNC_INCLUDE_ORIGINAL ?? 'true') !== 'false',
    settleMinutes: Number(e.MEDIA_SYNC_SETTLE_MINUTES ?? 10),
    concurrency: Math.max(1, Math.min(4, Number(e.MEDIA_SYNC_CONCURRENCY ?? 2))),
    publishNew: (e.MEDIA_SYNC_PUBLISH_NEW ?? 'true') !== 'false',
    audioBitrate: e.MEDIA_SYNC_AUDIO_BITRATE || '128k',
    // âm lượng tiếng nền (nhạc, hiệu ứng) khi trộn với giọng: 0.3 = 30%. Đổi giá trị này thì
    // nâng PIPELINE_VERSION để các tập đã có được trộn lại.
    backgroundVolume: Math.max(0, Math.min(1, Number(e.MEDIA_SYNC_BACKGROUND_VOLUME ?? 0.3))),
    hlsTime: Number(e.MEDIA_SYNC_HLS_TIME ?? 2),
  };
  const missing = [];
  if (!cfg.syncKey || !cfg.syncSecret) missing.push('YC_SYNC_KEY_ID/YC_SYNC_SECRET');
  if (!cfg.supabaseUrl || !cfg.serviceKey) missing.push('SUPABASE_URL/SUPABASE_SERVICE_ROLE_KEY');
  if (!SAFE_SEGMENT.test(cfg.sourceName)) missing.push('MEDIA_SYNC_SOURCE (chữ Latinh, số, _ -)');
  return { cfg, missing };
}

// ---------------------------------------------------------------- hàm thuần (có test)

/** '100_Likes_and_We_re_Over' -> '100 Likes and We're Over' */
export function humanizeTitle(folder) {
  return folder
    .replace(/([A-Za-z])_(re|s|t|ll|ve|d|m)(?=_|$)/g, "$1'$2")
    .replace(/_+/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

/** tên thư mục nguồn -> đoạn đường dẫn an toàn, ví dụ '3000-loyal-men-saved-my-factory' */
export function slugify(folder) {
  const s = folder.normalize('NFKD').replace(/[̀-ͯ]/g, '').toLowerCase()
    .replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '').slice(0, 80);
  return s || createHash('sha1').update(folder).digest('hex').slice(0, 12);
}

/**
 * Gom danh sách object thành tập: Map "<phim>/<NN>" -> {series, ep, number, files: Map(rel -> obj)}.
 * Chỉ nhận thư mục tập là số (01, 2, 103...).
 */
export function groupEpisodes(objects, srcPrefix) {
  const eps = new Map();
  for (const o of objects) {
    if (!o.Key.startsWith(srcPrefix)) continue;
    const parts = o.Key.slice(srcPrefix.length).split('/');
    if (parts.length < 3) continue;
    const [series, ep, ...rest] = parts;
    if (!/^\d{1,4}$/.test(ep) || !series) continue;
    const id = `${series}/${ep}`;
    if (!eps.has(id)) eps.set(id, { series, ep, number: Number(ep), files: new Map() });
    eps.get(id).files.set(rest.join('/'), o);
  }
  for (const e of eps.values()) if (e.number < 1) eps.delete(`${e.series}/${e.ep}`);
  return eps;
}

/**
 * Tập đã đủ file để đóng gói chưa và gồm những ngôn ngữ nào.
 * Trả {ready, reason?, langs: ['ru', ..., 'original']} (ngôn ngữ mặc định đứng đầu, gốc cuối).
 */
export function inspectEpisode(ep, cfg, now = Date.now()) {
  const f = ep.files;
  if (!f.has('video.mp4')) return { ready: false, reason: 'thiếu video.mp4', langs: [] };
  if (!f.has('background.wav')) return { ready: false, reason: 'thiếu background.wav', langs: [] };
  const langs = [];
  for (const rel of f.keys()) {
    const m = /^([^/]+)\/voice\.wav$/.exec(rel);
    if (m && LANG.test(m[1]) && (m[1] !== 'original' || cfg.includeOriginal)) langs.push(m[1]);
  }
  if (!langs.some((l) => l !== 'original')) return { ready: false, reason: 'chưa có giọng lồng tiếng', langs: [] };
  langs.sort((a, b) => rank(a, cfg) - rank(b, cfg) || a.localeCompare(b));
  const newest = Math.max(...[...f.values()].map((o) => new Date(o.LastModified).getTime() || 0));
  if (now - newest < cfg.settleMinutes * 60_000) return { ready: false, reason: 'file vừa đổi, chờ ổn định', langs };
  return { ready: true, langs };
}

function rank(lang, cfg) {
  if (lang === cfg.defaultLang) return 0;
  if (lang === 'original') return 2;
  return 1;
}

/** Mã nguồn của tập: đổi khi một file dùng để đóng gói đổi (metadata.json không tính). */
export function fingerprint(ep, langs) {
  const used = ['video.mp4', 'background.wav'];
  for (const l of langs) used.push(`${l}/voice.wav`, `${l}/sub.srt`);
  const lines = used.filter((r) => ep.files.has(r)).sort()
    .map((r) => `${r}:${ep.files.get(r).ETag ?? ''}:${ep.files.get(r).Size ?? ''}`);
  return createHash('sha256').update([PIPELINE_VERSION, ...lines].join('\n')).digest('hex');
}

/**
 * Playlist ffmpeg (single_file) -> mẫu lưu database: tên file thành {{URI}}; kèm băng thông
 * đỉnh (bit/s) tính từ EXTINF và EXT-X-BYTERANGE.
 */
export function templatePlaylist(text, fileName) {
  const lines = text.replace(/\r/g, '').split('\n');
  let peak = 0;
  let dur = null;
  const out = lines.map((line) => {
    if (line.startsWith('#EXTINF:')) dur = parseFloat(line.slice(8));
    const br = /^#EXT-X-BYTERANGE:(\d+)/.exec(line);
    if (br && dur > 0) peak = Math.max(peak, Math.ceil((Number(br[1]) * 8) / dur));
    if (line === fileName) return '{{URI}}';
    return line.replace(`URI="${fileName}"`, 'URI="{{URI}}"');
  });
  if (!out.includes('{{URI}}')) throw new Error(`playlist không trỏ tới ${fileName}`);
  return { playlist: out.join('\n').trimEnd() + '\n', bandwidth: peak };
}

/** profile/level của ffprobe -> chuỗi CODECS của HLS, ví dụ High 3.1 -> avc1.64001f */
export function avcCodec(profile, level) {
  const p = { 'Constrained Baseline': '42e0', Baseline: '4200', Main: '4d40', High: '6400' }[profile] ?? '6400';
  const l = Number.isFinite(Number(level)) && Number(level) > 0 ? Number(level) : 31;
  return `avc1.${p}${l.toString(16).padStart(2, '0')}`;
}

/** Map tên phim -> object "<SRC_PREFIX><Tên_Phim>/metadata.json" (metadata cấp phim). */
export function seriesMetaObjects(objects, srcPrefix) {
  const out = new Map();
  for (const o of objects) {
    if (!o.Key.startsWith(srcPrefix)) continue;
    const parts = o.Key.slice(srcPrefix.length).split('/');
    if (parts.length === 2 && parts[0] && parts[1] === 'metadata.json' && (o.Size ?? 1) > 0) out.set(parts[0], o);
  }
  return out;
}

const text = (v) => (typeof v === 'string' && v.trim() ? v.trim() : null);

/**
 * metadata.json cấp phim (khối "raw" hoặc chính nó) -> dữ liệu cho media_sync_drama():
 * tên/mô tả/thể loại tiếng Nga, link poster gốc; status và phần còn lại chỉ để lưu (không ẩn phim).
 */
export function dramaPayload(json) {
  const r = json?.raw && typeof json.raw === 'object' ? json.raw : (json ?? {});
  const tags = (Array.isArray(r.genres_ru) ? r.genres_ru : [])
    .map((t) => text(String(t))).filter(Boolean)
    .filter((t, i, all) => all.indexOf(t) === i).slice(0, 12);
  const cover = text(r.cover);
  return {
    title: text(r.title_ru),
    description: text(r.description_ru),
    tags,
    cover_src: cover && /^https:\/\//i.test(cover) ? cover : null,
    status: text(r.status),
    meta: {
      source: r.source ?? null, series_url: r.series_url ?? null, book_id: r.book_id ?? null,
      title: r.title ?? null, genres: Array.isArray(r.genres) ? r.genres : [], is_ai: r.is_ai ?? null,
      lang: r.lang ?? null, total_episodes: r.total_episodes ?? null, paid_start: r.paid_start ?? null,
      video_kind: r.video_kind ?? null, free_available: r.free_available ?? null,
    },
  };
}

/** Lấy tên/thể loại của phim từ metadata.json của tập nếu pipeline có ghi. */
export function seriesInfo(meta) {
  const title = [meta?.series_title_ru, meta?.title_ru].find((v) => typeof v === 'string' && v.trim());
  const g = meta?.genre;
  const tags = (Array.isArray(g) ? g : typeof g === 'string' ? g.split(',') : [])
    .map((t) => String(t).trim()).filter(Boolean).slice(0, 10);
  return { title: title?.trim() ?? null, tags };
}

// ---------------------------------------------------------------- chạy lệnh, S3

function run(cmd, args) {
  return new Promise((resolve, reject) => {
    const p = spawn(cmd, args, { stdio: ['ignore', 'pipe', 'pipe'] });
    let out = '';
    let err = '';
    p.stdout.on('data', (d) => { out += d; });
    p.stderr.on('data', (d) => { err += d; });
    p.on('error', reject);
    p.on('close', (code) => (code === 0 ? resolve(out) : reject(new Error(`${cmd} ${code}: ${err.slice(-800)}`))));
  });
}

async function probe(file) {
  const j = JSON.parse(await run('ffprobe', ['-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', file]));
  const v = j.streams.find((s) => s.codec_type === 'video');
  if (!v) throw new Error('video.mp4 không có hình');
  const [n, d] = String(v.avg_frame_rate || v.r_frame_rate || '25/1').split('/').map(Number);
  return {
    width: v.width, height: v.height,
    codec: v.codec_name, profile: v.profile, level: v.level,
    fps: d ? Math.round((n / d) * 1000) / 1000 : 25,
    duration: Number(j.format.duration) || Number(v.duration) || null,
  };
}

function s3(cfg, key, secret) {
  return new S3Client({
    endpoint: cfg.endpoint, region: cfg.region, forcePathStyle: true,
    credentials: { accessKeyId: key, secretAccessKey: secret },
  });
}

async function listAll(client, bucket, prefix) {
  const out = [];
  let token;
  do {
    const r = await client.send(new ListObjectsV2Command({ Bucket: bucket, Prefix: prefix, ContinuationToken: token }));
    out.push(...(r.Contents ?? []));
    token = r.IsTruncated ? r.NextContinuationToken : undefined;
  } while (token);
  return out;
}

async function download(client, bucket, key, file) {
  const r = await client.send(new GetObjectCommand({ Bucket: bucket, Key: key }));
  await pipeline(r.Body, createWriteStream(file));
}

async function upload(client, bucket, key, file, contentType) {
  const { size } = await stat(file);
  await client.send(new PutObjectCommand({
    Bucket: bucket, Key: key, Body: createReadStream(file), ContentLength: size, ContentType: contentType,
    // đường dẫn có mã phiên bản nên nội dung không bao giờ đổi
    CacheControl: 'public, max-age=2592000, immutable',
  }));
}

// ---------------------------------------------------------------- xử lý một tập

const HLS = (cfg, segFile, playlist) => [
  '-f', 'hls', '-hls_time', String(cfg.hlsTime), '-hls_playlist_type', 'vod',
  '-hls_segment_type', 'fmp4', '-hls_flags', 'single_file+independent_segments',
  '-hls_segment_filename', segFile, playlist,
];

async function processEpisode(ctx, ep, langs, fp) {
  const { cfg, src, covers, db, log } = ctx;
  const tag = `${ep.series}/${ep.ep}`;
  const tmp = await mkdtemp(join(tmpdir(), 'media-sync-'));
  try {
    // nguồn và kết quả ở hai thư mục riêng: cả hai đều có "video.mp4"
    const dir = join(tmp, 'out');
    await mkdir(dir);
    await mkdir(join(tmp, 'src'));
    const srcKey = (rel) => `${cfg.srcPrefix}${ep.series}/${ep.ep}/${rel}`;
    const local = (rel) => join(tmp, 'src', rel.replace(/\//g, '__'));

    const need = ['video.mp4', 'background.wav'];
    for (const l of langs) {
      need.push(`${l}/voice.wav`);
      if ((ep.files.get(`${l}/sub.srt`)?.Size ?? 0) > 0) need.push(`${l}/sub.srt`);
    }
    if (ep.files.has('metadata.json')) need.push('metadata.json');
    for (const rel of need) await download(src, cfg.bucket, srcKey(rel), local(rel));

    const meta = ep.files.has('metadata.json')
      ? JSON.parse(await readFile(local('metadata.json'), 'utf8').catch(() => '{}'))
      : null;
    if (meta && meta.status && meta.status !== 'done') throw new Error(`metadata status = ${meta.status}`);

    const info = await probe(local('video.mp4'));
    if (info.codec !== 'h264') throw new Error(`video ${info.codec}, cần h264`);

    // video: chép nguyên luồng hình (không mã hoá lại), bỏ tiếng
    await run('ffmpeg', ['-v', 'error', '-y', '-i', local('video.mp4'), '-map', '0:v:0', '-c', 'copy',
      ...HLS(cfg, join(dir, 'video.mp4'), join(dir, 'video.m3u8'))]);
    const video = templatePlaylist(await readFile(join(dir, 'video.m3u8'), 'utf8'), 'video.mp4');

    // mỗi ngôn ngữ: tiếng nền + giọng, cắt đúng độ dài video
    const tracks = [];
    for (const lang of langs) {
      const file = `audio-${lang}.mp4`;
      const args = ['-v', 'error', '-y', '-i', local('background.wav'), '-i', local(`${lang}/voice.wav`),
        '-filter_complex',
        `[0:a]aresample=48000,aformat=channel_layouts=stereo,volume=${cfg.backgroundVolume}[b];`
        + '[1:a]aresample=48000,aformat=channel_layouts=stereo[v];'
        // tiếng nền nhỏ đi thì cả bản trộn nhỏ theo: chuẩn hoá về -16 LUFS (mức quen thuộc
        // của video trên điện thoại) để tổng âm lượng như cũ, chỉ giọng rõ hơn nền
        + '[b][v]amix=inputs=2:duration=longest:normalize=0,loudnorm=I=-16:TP=-1.5:LRA=11,aresample=48000[a]',
        '-map', '[a]', '-c:a', 'aac', '-b:a', cfg.audioBitrate, '-ac', '2'];
      if (info.duration) args.push('-t', String(info.duration));
      await run('ffmpeg', [...args, ...HLS(cfg, join(dir, file), join(dir, `audio-${lang}.m3u8`))]);
      const pl = templatePlaylist(await readFile(join(dir, `audio-${lang}.m3u8`), 'utf8'), file);

      // phụ đề không bắt buộc: file rỗng/hỏng thì bỏ qua, tập vẫn lên app với tiếng. Khi pipeline
      // ghi lại sub.srt, ETag đổi nên tập được xử lý lại và có phụ đề.
      let subtitle = null;
      if ((ep.files.get(`${lang}/sub.srt`)?.Size ?? 0) > 0) {
        try {
          await run('ffmpeg', ['-v', 'error', '-y', '-i', local(`${lang}/sub.srt`), '-f', 'webvtt', join(dir, `sub-${lang}.vtt`)]);
          subtitle = await readFile(join(dir, `sub-${lang}.vtt`), 'utf8');
          if (!subtitle.startsWith('WEBVTT')) subtitle = null;
        } catch (err) {
          log(`! ${tag}: bỏ qua phụ đề ${lang}: ${String(err.message).split('\n')[0].slice(0, 200)}`);
        }
      } else if (ep.files.has(`${lang}/sub.srt`)) {
        log(`! ${tag}: ${lang}/sub.srt rỗng, chưa có phụ đề ${lang}`);
      }
      tracks.push({
        lang,
        hls_lang: lang === 'original' ? cfg.originalLang : lang,
        name: LANG_NAMES[lang] ?? lang,
        default: tracks.length === 0,
        file, playlist: pl.playlist, codecs: 'mp4a.40.2', bandwidth: pl.bandwidth || 140000, channels: '2',
        subtitle,
      });
    }

    // ảnh bìa tập: khung hình ở giây thứ 2 (hoặc 1/3 thời lượng nếu tập rất ngắn)
    let coverUrl = null;
    const slug = slugify(ep.series);
    const short = fp.slice(0, 12);
    if (covers) {
      const at = Math.min(2, (info.duration || 6) / 3);
      await run('ffmpeg', ['-v', 'error', '-y', '-ss', String(at), '-i', local('video.mp4'), '-frames:v', '1',
        '-vf', 'scale=540:-2', '-q:v', '4', '-update', '1', join(dir, 'cover.jpg')]);
      const key = `covers/${slug}/ep-${String(ep.number).padStart(3, '0')}-${short}.jpg`;
      await upload(covers, cfg.coversBucket, key, join(dir, 'cover.jpg'), 'image/jpeg');
      const u = new URL(`${cfg.coversBaseUrl || `${cfg.endpoint}/${cfg.coversBucket}`}/${key}`);
      u.searchParams.set('v', short);
      coverUrl = u.toString();
    }

    const basePath = `${cfg.outPrefix}${slug}/${String(ep.number).padStart(3, '0')}/${short}`;
    await upload(src, cfg.bucket, `${basePath}/video.mp4`, join(dir, 'video.mp4'), 'video/mp4');
    for (const t of tracks) await upload(src, cfg.bucket, `${basePath}/${t.file}`, join(dir, t.file), 'audio/mp4');

    const { title, tags } = seriesInfo(meta);
    const { error } = await db.rpc('media_sync_upsert', {
      p: {
        source_key: `${cfg.sourceName}/${ep.series}`,
        title: title ?? humanizeTitle(ep.series),
        title_final: Boolean(title),
        tags,
        poster_url: ep.isFirst ? coverUrl : null,
        publish: cfg.publishNew,
        episode: {
          number: ep.number,
          duration: info.duration,
          width: info.width,
          height: info.height,
          cover_url: coverUrl,
          base_path: basePath,
          fingerprint: fp,
          video: {
            file: 'video.mp4', playlist: video.playlist, bandwidth: video.bandwidth || 2000000,
            codecs: avcCodec(info.profile, info.level), resolution: `${info.width}x${info.height}`,
            frame_rate: info.fps,
          },
          tracks,
        },
      },
    });
    if (error) throw new Error(`media_sync_upsert: ${error.message}`);
    log(`✓ ${tag} -> ${basePath} [${langs.join(', ')}]`);
  } finally {
    await rm(tmp, { recursive: true, force: true });
  }
}

// ---------------------------------------------------------------- metadata cấp phim

const POSTER_MAX_BYTES = 10 * 1024 * 1024;

// Poster gốc -> JPG rộng tối đa 600 px trên bucket ảnh (không trỏ thẳng sang site nguồn:
// link có thể chết, và CSP của web chỉ cho ảnh từ tên miền ảnh của mình).
async function rehostPoster(ctx, series, src) {
  const { cfg, covers } = ctx;
  const res = await fetch(src, { redirect: 'follow', signal: AbortSignal.timeout(30_000) });
  if (!res.ok) throw new Error(`poster HTTP ${res.status}`);
  if (!/^image\//i.test(res.headers.get('content-type') ?? '')) throw new Error('poster không phải ảnh');
  const bytes = Buffer.from(await res.arrayBuffer());
  if (bytes.length === 0 || bytes.length > POSTER_MAX_BYTES) throw new Error(`poster ${bytes.length} byte`);
  const tmp = await mkdtemp(join(tmpdir(), 'media-sync-poster-'));
  try {
    await writeFile(join(tmp, 'in'), bytes);
    // mã hoá lại: chỉ giữ ảnh, bỏ mọi thứ khác trong file gốc
    await run('ffmpeg', ['-v', 'error', '-y', '-i', join(tmp, 'in'), '-frames:v', '1',
      '-vf', "scale='min(600,iw)':-2", '-q:v', '3', '-update', '1', join(tmp, 'poster.jpg')]);
    const version = createHash('sha256').update(bytes).digest('hex').slice(0, 12);
    const key = `covers/${slugify(series)}/poster-${version}.jpg`;
    await upload(covers, cfg.coversBucket, key, join(tmp, 'poster.jpg'), 'image/jpeg');
    const u = new URL(`${cfg.coversBaseUrl || `${cfg.endpoint}/${cfg.coversBucket}`}/${key}`);
    u.searchParams.set('v', version);
    return u.toString();
  } finally {
    await rm(tmp, { recursive: true, force: true });
  }
}

/** Áp metadata.json cấp phim đã đổi (ETag khác lần trước) cho các phim đã có. */
async function syncDramas(ctx, metaObjs, args) {
  const { cfg, src, covers, db, log } = ctx;
  if (!metaObjs.size) return 0;
  const { data: state, error } = await db.rpc('media_sync_drama_state', { p_source_prefix: `${cfg.sourceName}/` });
  if (error) throw new Error(`media_sync_drama_state: ${error.message}`);
  const known = new Map((state ?? []).map((r) => [r.source_key, r]));
  let failed = 0;
  for (const [series, obj] of [...metaObjs].sort(([a], [b]) => a.localeCompare(b))) {
    if (args.only && series !== args.only) continue;
    const sourceKey = `${cfg.sourceName}/${series}`;
    const prev = known.get(sourceKey);
    if (!prev) continue; // phim chưa có tập nào lên app: áp ở lần chạy sau
    if (!args.force && prev.etag === obj.ETag) continue;
    if (args.dryRun) {
      log(`  sẽ cập nhật metadata phim ${series}`);
      continue;
    }
    try {
      const r = await src.send(new GetObjectCommand({ Bucket: cfg.bucket, Key: obj.Key }));
      const p = dramaPayload(JSON.parse(await r.Body.transformToString('utf8')));
      let posterUrl = null;
      if (p.cover_src && covers && (p.cover_src !== prev.cover_src || !prev.has_poster || args.force)) {
        try {
          posterUrl = await rehostPoster(ctx, series, p.cover_src);
        } catch (err) {
          log(`! ${series}: không lấy được poster (${err.message}), giữ ảnh bìa cũ`);
        }
      }
      const { error: e2 } = await db.rpc('media_sync_drama', {
        p: {
          source_key: sourceKey, etag: obj.ETag, title: p.title, description: p.description, tags: p.tags,
          // poster lỗi thì không ghi cover_src, lần metadata đổi sau thử lại
          poster_url: posterUrl, cover_src: posterUrl ? p.cover_src : null, status: p.status, meta: p.meta,
        },
      });
      if (e2) throw new Error(`media_sync_drama: ${e2.message}`);
      log(`✓ metadata ${series} -> «${p.title ?? '(giữ tên)'}»${p.status && p.status !== 'ok' ? ` [${p.status}]` : ''}`);
    } catch (err) {
      failed++;
      log(`✗ metadata ${series}: ${err.message}`);
    }
  }
  return failed;
}

// ---------------------------------------------------------------- chương trình

async function main(argv) {
  const args = { dryRun: false, force: false, only: null, limit: Infinity };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--dry-run') args.dryRun = true;
    else if (a === '--force') args.force = true;
    else if (a === '--only') args.only = argv[++i];
    else if (a === '--limit') args.limit = Number(argv[++i]);
    else if (a === '--healthcheck') {
      await run('ffmpeg', ['-version']);
      console.log('ok');
      return 0;
    } else {
      console.error(`không hiểu tham số: ${a}`);
      return 2;
    }
  }

  const { cfg, missing } = loadConfig();
  if (missing.length) {
    console.error(`thiếu cấu hình: ${missing.join(', ')}`);
    return 2;
  }
  const log = (m) => console.log(`${new Date().toISOString()} ${m}`);
  const src = s3(cfg, cfg.syncKey, cfg.syncSecret);
  const covers = cfg.coversBucket && cfg.coversKey && cfg.coversSecret ? s3(cfg, cfg.coversKey, cfg.coversSecret) : null;
  if (!covers) log('! chưa cấu hình bucket ảnh bìa (YC_COVERS_BUCKET, YC_S3_*): bỏ qua ảnh bìa');
  const db = createClient(cfg.supabaseUrl, cfg.serviceKey, { auth: { persistSession: false } });

  const objects = await listAll(src, cfg.bucket, cfg.srcPrefix);
  const eps = groupEpisodes(objects, cfg.srcPrefix);
  const { data: state, error } = await db.rpc('media_sync_state', { p_source_prefix: `${cfg.sourceName}/` });
  if (error) throw new Error(`media_sync_state: ${error.message}`);
  const done = new Map((state ?? []).map((r) => [`${r.source_key}#${r.episode_number}`, r.fingerprint]));

  // tập nhỏ nhất của mỗi phim cấp poster cho phim
  const firstOf = new Map();
  for (const e of eps.values()) firstOf.set(e.series, Math.min(firstOf.get(e.series) ?? Infinity, e.number));

  const todo = [];
  const waiting = [];
  let upToDate = 0;
  for (const e of [...eps.values()].sort((a, b) => a.series.localeCompare(b.series) || a.number - b.number)) {
    if (args.only && e.series !== args.only) continue;
    const r = inspectEpisode(e, cfg);
    if (!r.ready) {
      waiting.push(`${e.series}/${e.ep}: ${r.reason}`);
      continue;
    }
    const fp = fingerprint(e, r.langs);
    if (!args.force && done.get(`${cfg.sourceName}/${e.series}#${e.number}`) === fp) {
      upToDate++;
      continue;
    }
    e.isFirst = e.number === firstOf.get(e.series);
    todo.push({ e, langs: r.langs, fp });
  }
  const batch = todo.slice(0, args.limit);
  log(`nguồn ${cfg.bucket}/${cfg.srcPrefix}: ${eps.size} tập; đã đồng bộ ${upToDate}; cần xử lý ${todo.length}`
    + `${batch.length < todo.length ? ` (lần này ${batch.length})` : ''}; chưa sẵn sàng ${waiting.length}`);
  for (const w of waiting.slice(0, 20)) log(`  … ${w}`);
  const ctx = { cfg, src, covers, db, log };
  const metaObjs = seriesMetaObjects(objects, cfg.srcPrefix);
  if (args.dryRun) {
    for (const t of batch) log(`  sẽ xử lý ${t.e.series}/${t.e.ep} [${t.langs.join(', ')}]`);
    await syncDramas(ctx, metaObjs, args);
    return 0;
  }

  let failed = 0;
  const queue = [...batch];
  await Promise.all(Array.from({ length: cfg.concurrency }, async () => {
    for (let t = queue.shift(); t; t = queue.shift()) {
      try {
        await processEpisode(ctx, t.e, t.langs, t.fp);
      } catch (err) {
        failed++;
        log(`✗ ${t.e.series}/${t.e.ep}: ${err.message}`);
      }
    }
  }));
  log(`xong: ${batch.length - failed} tập, lỗi ${failed}`);
  // sau các tập: phim mới vừa được tạo cũng nhận metadata ngay trong lần chạy này
  const metaFailed = await syncDramas(ctx, metaObjs, args);
  return failed || metaFailed ? 1 : 0;
}

if (import.meta.url === `file://${process.argv[1]}`) {
  main(process.argv.slice(2)).then((code) => process.exit(code), (err) => {
    console.error(err);
    process.exit(1);
  });
}
