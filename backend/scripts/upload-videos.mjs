// Tải video đã chuẩn hóa (scripts/prepare-videos.sh) lên Yandex Object Storage và tạo file
// CSV tập phim cho scripts/import-csv.mjs.
//
//   YC_S3_KEY_ID=... YC_S3_SECRET=... YC_BUCKET=phim-video YC_COVERS_BUCKET=phim-covers \
//     node scripts/upload-videos.mjs <thư_mục_đã_chuẩn_hóa> [--csv tap.csv] [--prefix videos]
//                                    [--concurrency 3] [--force] [--dry-run]
//
// Thư mục vào là thư mục ra của prepare-videos.sh: <tên phim>/ep-001.mp4, ep-001.jpg, poster.jpg.
// - Video lên bucket riêng tư YC_BUCKET: videos/<tên-phim-không-dấu>/ep-001.mp4. Chỉ CDN đọc được
//   bucket này; app nhận link đã ký từ server (migration 20261024000100_cdn_signed_urls.sql).
// - Ảnh bìa tập và poster lên bucket công khai YC_COVERS_BUCKET (không bắt buộc; bỏ trống thì
//   không tải ảnh, app dùng ảnh bìa của phim).
// - File trên bucket đã giống hệt (so MD5) thì bỏ qua, nên chạy lại bao nhiêu lần cũng được.
// - Cuối cùng ghi <thư_mục>/episodes-upload.csv (drama_title, episode_number, video_path,
//   cover_url, duration_seconds) để nhập bằng: npm run import -- --episodes <file csv>.
//
// Biến môi trường khác: YC_S3_ENDPOINT (mặc định https://storage.yandexcloud.net),
// YC_S3_REGION (mặc định ru-central1), YC_COVERS_BASE_URL (link công khai của bucket ảnh,
// mặc định https://storage.yandexcloud.net/<YC_COVERS_BUCKET>).
// Khóa S3 là khóa tĩnh của tài khoản dịch vụ có quyền ghi bucket: chỉ dùng trên máy của bạn.

import { createHash } from 'node:crypto';
import { createReadStream, existsSync, readdirSync, statSync, writeFileSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { basename, join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';
import { HeadObjectCommand, PutObjectCommand, S3Client } from '@aws-sdk/client-s3';
import { publicCoverUrl } from '../supabase/functions/_shared/cover-url.mjs';

const arg = (name) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : undefined;
};
const flag = (name) => process.argv.includes(`--${name}`);
const valueArgs = new Set(['--csv', '--prefix', '--concurrency']);
const positional = process.argv.slice(2).filter((a, i, all) => !a.startsWith('--') && !valueArgs.has(all[i - 1]));

// chạy qua "npm run videos:upload -- <thư mục>" thì đường dẫn tính từ thư mục bạn đang đứng
const cwd = process.env.INIT_CWD || process.cwd();
const root = positional[0] && resolve(cwd, positional[0]);
const dryRun = flag('dry-run');
const force = flag('force');
const prefix = (arg('prefix') ?? 'videos').replace(/^\/+|\/+$/g, '');
const concurrency = Math.max(1, parseInt(arg('concurrency') ?? '3', 10) || 3);
const csvPath = resolve(cwd, arg('csv') ?? join(root ?? '.', 'episodes-upload.csv'));

const env = process.env;
const bucket = env.YC_BUCKET;
const coversBucket = env.YC_COVERS_BUCKET || '';
const endpoint = env.YC_S3_ENDPOINT || 'https://storage.yandexcloud.net';
const coversBaseUrl = (env.YC_COVERS_BASE_URL || (coversBucket ? `${endpoint}/${coversBucket}` : '')).replace(/\/+$/, '');

if (!root || !existsSync(root) || !statSync(root).isDirectory()
    || (!dryRun && (!env.YC_S3_KEY_ID || !env.YC_S3_SECRET || !bucket))) {
  console.error('Cách dùng: YC_S3_KEY_ID=... YC_S3_SECRET=... YC_BUCKET=... [YC_COVERS_BUCKET=...] \\\n'
    + '  node scripts/upload-videos.mjs <thư_mục_đã_chuẩn_hóa> [--csv tap.csv] [--prefix videos] [--force] [--dry-run]');
  process.exit(1);
}

// cùng quy tắc với ràng buộc episodes_video_path_check trong database
const SAFE_KEY = /^[A-Za-z0-9_-][A-Za-z0-9._-]*(\/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$/;
if (prefix && !SAFE_KEY.test(prefix)) {
  console.error(`--prefix chỉ được dùng chữ Latinh, số, '.', '_', '-' và '/': "${prefix}"`);
  process.exit(1);
}

const TYPES = {
  mp4: { type: 'video/mp4', cache: 'public, max-age=2592000' },
  jpg: { type: 'image/jpeg', cache: 'public, max-age=86400' },
};

// ---------------------------------------------------------------- tên thư mục trên bucket

// Tên phim tiếng Nga/Việt -> chữ Latinh không dấu cho đường dẫn: "Тайная жена" -> "taynaya-zhena".
const RU = {
  а: 'a', б: 'b', в: 'v', г: 'g', д: 'd', е: 'e', ё: 'e', ж: 'zh', з: 'z', и: 'i', й: 'y', к: 'k',
  л: 'l', м: 'm', н: 'n', о: 'o', п: 'p', р: 'r', с: 's', т: 't', у: 'u', ф: 'f', х: 'kh', ц: 'ts',
  ч: 'ch', ш: 'sh', щ: 'shch', ъ: '', ы: 'y', ь: '', э: 'e', ю: 'yu', я: 'ya',
  і: 'i', ї: 'yi', є: 'ye', ґ: 'g', đ: 'd',
};
const shortHash = (text, n) => createHash('sha1').update(text).digest('hex').slice(0, n);
function slugify(title) {
  const slug = [...title.toLowerCase()].map((c) => RU[c] ?? c).join('')
    .normalize('NFD').replace(/\p{M}/gu, '')
    .replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '')
    .slice(0, 60).replace(/-+$/, '');
  return slug || `drama-${shortHash(title, 8)}`;
}

// ---------------------------------------------------------------- tìm file

const EP_FILE = /^ep-(\d{3,})\.mp4$/;
function episodesIn(dir) {
  return readdirSync(dir)
    .map((name) => EP_FILE.exec(name))
    .filter(Boolean)
    .map((m) => ({ number: parseInt(m[1], 10), video: join(dir, m[0]), cover: join(dir, m[0].replace(/\.mp4$/, '.jpg')) }))
    .sort((a, b) => a.number - b.number);
}

const dramaDirs = readdirSync(root, { withFileTypes: true })
  .filter((d) => d.isDirectory() && !d.name.startsWith('.'))
  .map((d) => join(root, d.name));
// cũng nhận trường hợp chỉ đưa vào thư mục của một phim
if (episodesIn(root).length) dramaDirs.push(root);

const dramas = dramaDirs
  // tên file trên macOS có thể ở dạng NFD: chuẩn hóa để khớp tên phim trong database
  .map((dir) => ({ dir, title: basename(dir).normalize('NFC'), episodes: episodesIn(dir) }))
  .filter((d) => d.episodes.length)
  .sort((a, b) => a.title.localeCompare(b.title));

const slugOwner = new Map();
for (const d of dramas) {
  let slug = slugify(d.title);
  if (slugOwner.has(slug) && slugOwner.get(slug) !== d.title) slug = `${slug}-${shortHash(d.title, 6)}`;
  slugOwner.set(slug, d.title);
  d.slug = slug;
}

if (!dramas.length) {
  console.error(`Không thấy file ep-001.mp4... nào trong ${root}. Chạy scripts/prepare-videos.sh trước.`);
  process.exit(1);
}

// ---------------------------------------------------------------- thời lượng (ffprobe)

const hasFfprobe = spawnSync('ffprobe', ['-version'], { stdio: 'ignore' }).status === 0;
if (!hasFfprobe) console.warn('Không có ffprobe (brew install ffmpeg): cột duration_seconds sẽ để trống.');
function durationOf(file) {
  if (!hasFfprobe) return '';
  const r = spawnSync('ffprobe', ['-v', 'error', '-show_entries', 'format=duration', '-of', 'default=nw=1:nk=1', file],
    { encoding: 'utf8' });
  const seconds = parseFloat(r.stdout);
  return Number.isFinite(seconds) ? String(Math.round(seconds)) : '';
}

// ---------------------------------------------------------------- tải lên

const s3 = dryRun ? null : new S3Client({
  endpoint,
  region: env.YC_S3_REGION || 'ru-central1',
  credentials: { accessKeyId: env.YC_S3_KEY_ID, secretAccessKey: env.YC_S3_SECRET },
  // https://storage.yandexcloud.net/<bucket>/<key>: không lỗi chứng chỉ khi tên bucket có dấu chấm
  forcePathStyle: true,
  // Object Storage là dịch vụ tương thích S3: chỉ gửi/kiểm checksum CRC khi API bắt buộc,
  // tính toàn vẹn đã có Content-MD5 bên dưới
  requestChecksumCalculation: 'WHEN_REQUIRED',
  responseChecksumValidation: 'WHEN_REQUIRED',
});

async function md5Of(file) {
  const hash = createHash('md5');
  for await (const chunk of createReadStream(file)) hash.update(chunk);
  return hash.digest();
}

async function remoteObject(bucketName, key) {
  try {
    return await s3.send(new HeadObjectCommand({ Bucket: bucketName, Key: key }));
  } catch (e) {
    if (e?.$metadata?.httpStatusCode === 404 || e?.name === 'NotFound') return null;
    throw e;
  }
}

const stats = { uploaded: 0, skipped: 0, failed: 0 };
const replacedVideos = [];

// trả về true nếu file trên bucket đã đúng nội dung (vừa tải hoặc vốn đã có)
async function upload(bucketName, key, file) {
  const { type, cache } = TYPES[file.split('.').pop()];
  if (!SAFE_KEY.test(key)) throw new Error(`đường dẫn không hợp lệ: ${key}`);
  if (dryRun) {
    console.log(`  [thử] ${file} -> ${bucketName ?? '<YC_BUCKET>'}/${key}`);
    return true;
  }
  const md5 = await md5Of(file);
  const hex = md5.toString('hex');
  const remote = await remoteObject(bucketName, key);
  // PutObject một phần: ETag chính là MD5; thêm metadata md5 phòng khi file được tải nhiều phần
  const remoteMd5 = remote?.Metadata?.md5 ?? remote?.ETag?.replaceAll('"', '');
  if (!force && remote && remoteMd5 === hex && remote.ContentType === type && remote.CacheControl === cache) {
    stats.skipped++;
    return true;
  }
  await s3.send(new PutObjectCommand({
    Bucket: bucketName,
    Key: key,
    Body: await readFile(file),
    ContentType: type,
    CacheControl: cache,
    // bucket từ chối nếu dữ liệu bị hỏng trên đường truyền
    ContentMD5: md5.toString('base64'),
    Metadata: { md5: hex },
  }));
  stats.uploaded++;
  if (bucketName === bucket && remote && remoteMd5 !== hex) replacedVideos.push(`/${key}`);
  console.log(`  đã tải: ${bucketName}/${key}`);
  return true;
}

async function pool(items, limit, worker) {
  let next = 0;
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, async () => {
    while (next < items.length) await worker(items[next++]);
  }));
}

if (!coversBucket) console.warn('Chưa đặt YC_COVERS_BUCKET: không tải ảnh bìa, cột cover_url để trống.');

const jobs = dramas.flatMap((d) => d.episodes.map((ep) => ({ drama: d, ep })));
const rows = [];
const posters = [];

for (const d of dramas) {
  console.log(`${d.title} -> ${prefix ? `${prefix}/` : ''}${d.slug}/ (${d.episodes.length} tập)`);
  const poster = join(d.dir, 'poster.jpg');
  if (coversBucket && existsSync(poster)) {
    const key = `covers/${d.slug}/poster.jpg`;
    try {
      await upload(coversBucket, key, poster);
      posters.push([d.title, publicCoverUrl(coversBaseUrl, key,
        (await md5Of(poster)).toString('hex'))]);
    } catch (e) {
      stats.failed++;
      console.error(`  LỖI poster ${poster}: ${e.message ?? e}`);
    }
  }
}

await pool(jobs, concurrency, async ({ drama, ep }) => {
  const stem = `ep-${String(ep.number).padStart(3, '0')}`;
  const videoPath = `${prefix ? `${prefix}/` : ''}${drama.slug}/${stem}.mp4`;
  try {
    await upload(bucket, videoPath, ep.video);
    let coverUrl = '';
    if (coversBucket && existsSync(ep.cover)) {
      const coverKey = `covers/${drama.slug}/${stem}.jpg`;
      await upload(coversBucket, coverKey, ep.cover);
      coverUrl = publicCoverUrl(coversBaseUrl, coverKey,
        (await md5Of(ep.cover)).toString('hex'));
    }
    rows.push({ title: drama.title, number: ep.number, videoPath, coverUrl, duration: durationOf(ep.video) });
  } catch (e) {
    stats.failed++;
    console.error(`  LỖI ${drama.title} tập ${ep.number}: ${e.name ?? ''} ${e.message ?? e}`);
  }
});

// ---------------------------------------------------------------- CSV cho import-csv.mjs

const csvField = (v) => (/[",\r\n]/.test(String(v)) ? `"${String(v).replaceAll('"', '""')}"` : String(v));
rows.sort((a, b) => a.title.localeCompare(b.title) || a.number - b.number);
const csv = ['drama_title,episode_number,video_path,cover_url,duration_seconds',
  ...rows.map((r) => [r.title, r.number, r.videoPath, r.coverUrl, r.duration].map(csvField).join(','))].join('\n');

console.log();
if (dryRun) {
  console.log('Chạy thử (--dry-run): không tải gì lên, không ghi CSV. Nội dung CSV sẽ là:\n');
  console.log(csv);
} else {
  console.log(`Đã tải ${stats.uploaded} file, bỏ qua ${stats.skipped} file không đổi, ${stats.failed} lỗi.`);
  if (rows.length) {
    // BOM để Excel mở đúng chữ Nga/Việt; import-csv.mjs tự bỏ BOM
    writeFileSync(csvPath, `${String.fromCharCode(0xfeff)}${csv}\n`);
    console.log(`File CSV tập phim (${rows.length} tập): ${csvPath}`);
    console.log(`Nhập vào database: npm run import -- --episodes "${csvPath}"`);
  } else {
    console.log('Không tập nào tải xong nên không ghi file CSV.');
  }
}
if (posters.length) {
  console.log('\nPoster phim, dán vào cột cover_url của dramas.csv:');
  for (const [title, url] of posters) console.log(`  ${title}: ${url}`);
}
if (replacedVideos.length) {
  console.log('\nCó video bị thay nội dung. Xóa bộ nhớ đệm CDN để khán giả nhận bản mới (thay <id_CDN>):');
  console.log(`  yc cdn cache purge --resource-id <id_CDN> --path ${replacedVideos.join(',')}`);
}
if (stats.failed) process.exitCode = 1;
