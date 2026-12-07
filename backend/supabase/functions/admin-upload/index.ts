// Ký link PUT để trang quản trị (/admin/) tải video/ảnh bìa thẳng từ trình duyệt lên
// Yandex Object Storage. File KHÔNG đi qua server này; khóa S3 nằm trong functions.env
// (YC_S3_KEY_ID / YC_S3_SECRET / YC_BUCKET, xem deploy/functions.env.example) và không
// bao giờ gửi về trình duyệt. Sau khi tải xong, trang quản trị gọi admin_upsert_episode()
// để lưu video_path; khán giả nhận link CDN đã ký như cũ.
//
// Yêu cầu (kèm JWT của quản trị viên, xem [functions.admin-upload] trong config.toml):
//   { dramaId, episodeNumber, contentType, size, kind: 'video' | 'cover' }   -> video tập phim
//       trả { url, headers, key, expiresIn }: PUT file với đúng headers này
//   { kind: 'poster', dramaId, contentType, size }                           -> poster phim
//   { kind: 'episode-cover', dramaId, episodeNumber, contentType, size }     -> ảnh bìa tập
//       poster/episode-cover lên bucket ảnh công khai, trả thêm publicUrl
//
// Đường dẫn video giữ nguyên thư mục của phim (videos/<slug>/ep-NNN.<ext>), nên tải lại
// tập nào là ghi đè đúng tập đó: khán giả vẫn có thể nhận bản cũ từ bộ nhớ đệm CDN tối đa
// 30 ngày — sau khi thay video, chạy lệnh xóa đệm trong docs/admin-panel.md.

import { createClient } from 'npm:@supabase/supabase-js@2.45.4';
import { presignPutUrl } from '../_shared/s3-presign.ts';
import { publicCoverUrl } from '../_shared/cover-url.mjs';
import { withEdgeTelemetry } from '../_shared/telemetry.ts';

const admin = createClient(
  Deno.env.get('SUPABASE_URL')!,
  Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!,
  { auth: { persistSession: false } },
);

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });

class HttpError extends Error {
  status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

// ---------------------------------------------------------------- cấu hình bucket

const keyId = Deno.env.get('YC_S3_KEY_ID');
const secretKey = Deno.env.get('YC_S3_SECRET');
const videoBucket = Deno.env.get('YC_BUCKET');
const coversBucket = Deno.env.get('YC_COVERS_BUCKET') ?? '';
const endpoint = Deno.env.get('YC_S3_ENDPOINT') ?? 'https://storage.yandexcloud.net';
const region = Deno.env.get('YC_S3_REGION') ?? 'ru-central1';
const coversBaseUrl = (Deno.env.get('YC_COVERS_BASE_URL') ??
  (coversBucket ? `${endpoint}/${coversBucket}` : '')).replace(/\/+$/, '');
const expires = Math.min(Math.max(parseInt(Deno.env.get('ADMIN_UPLOAD_TTL_SECONDS') ?? '3600', 10) || 3600, 60), 3600);

// cùng quy tắc với ràng buộc episodes_video_path_check trong database
const SAFE_KEY = /^[A-Za-z0-9_-][A-Za-z0-9._-]*(\/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$/;

const VIDEO_TYPES: Record<string, string> = {
  // phần mở rộng = loại file S3 sẽ trả về khi khán giả phát; app phát tốt nhất MP4 H.264
  'video/mp4': 'mp4',
  'video/quicktime': 'mov',
  'video/webm': 'webm',
  'video/x-matroska': 'mkv',
};
const IMAGE_TYPES: Record<string, string> = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };
// S3 single PUT nhận tối đa 5 GB; đủ cho ~2 giờ video đã nén theo docs/video-pipeline.md
const MAX_BYTES = 5 * 1024 ** 3;

// ---------------------------------------------------------------- tên thư mục trên bucket

// giống scripts/upload-videos.mjs: tên phim tiếng Nga -> chữ Latinh không dấu
const RU: Record<string, string> = {
  а: 'a', б: 'b', в: 'v', г: 'g', д: 'd', е: 'e', ё: 'e', ж: 'zh', з: 'z', и: 'i', й: 'y', к: 'k',
  л: 'l', м: 'm', н: 'n', о: 'o', п: 'p', р: 'r', с: 's', т: 't', у: 'u', ф: 'f', х: 'kh', ц: 'ts',
  ч: 'ch', ш: 'sh', щ: 'shch', ъ: '', ы: 'y', ь: '', э: 'e', ю: 'yu', я: 'ya',
  і: 'i', ї: 'yi', є: 'ye', ґ: 'g', đ: 'd',
};
function slugify(title: string) {
  const slug = [...title.toLowerCase()].map((c) => RU[c] ?? c).join('')
    .normalize('NFD').replace(/\p{M}/gu, '')
    .replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, '')
    .slice(0, 60).replace(/-+$/, '');
  if (!slug) throw new HttpError(400, 'BAD_TITLE');
  return slug;
}

// cùng Cache-Control với scripts/upload-videos.mjs để CDN cache "как у источника"
const CACHE = { video: 'public, max-age=2592000', image: 'public, max-age=86400' };

// ---------------------------------------------------------------- xử lý

// Claims of a JWT that Auth has just accepted (getUser below checks it first).
function jwtClaims(jwt: string): Record<string, unknown> {
  const part = jwt.split('.')[1] ?? '';
  try {
    const b64 = part.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(part.length / 4) * 4, '=');
    return JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(b64), (c) => c.charCodeAt(0))));
  } catch {
    return {};
  }
}

// Same rule as is_admin() (migration 20261112000100_admin_mfa.sql): an admin
// account whose session passed the authenticator-app code (aal2).
async function requireAdmin(req: Request) {
  const jwt = (req.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
  const { data: { user } } = await admin.auth.getUser(jwt);
  if (!user) throw new HttpError(401, 'NOT_AUTHENTICATED');
  const { data } = await admin.from('admin_users').select('user_id').eq('user_id', user.id).maybeSingle();
  if (!data) throw new HttpError(403, 'FORBIDDEN');
  if (jwtClaims(jwt).aal !== 'aal2') throw new HttpError(403, 'MFA_REQUIRED');
  return user;
}

async function dramaOf(dramaId: string) {
  if (!/^[0-9a-f-]{36}$/i.test(dramaId)) throw new HttpError(400, 'BAD_REQUEST');
  const { data: drama } = await admin.from('dramas').select('id, title').eq('id', dramaId).maybeSingle();
  if (!drama) throw new HttpError(404, 'DRAMA_NOT_FOUND');
  return drama;
}

// thư mục video của phim: lấy từ video_path của một tập đã có để tải tiếp vào đúng chỗ,
// không có thì sinh từ tên phim (videos/<slug>)
async function videoDir(dramaId: string, title: string) {
  const { data: ep } = await admin.from('episodes')
    .select('video_path').eq('drama_id', dramaId).not('video_path', 'is', null)
    .order('episode_number').limit(1).maybeSingle();
  const existing = ep?.video_path?.replace(/\/[^/]+$/, '');
  if (existing && SAFE_KEY.test(existing)) return existing;
  return `videos/${slugify(title)}`;
}

Deno.serve(withEdgeTelemetry('admin-upload', admin, async (req) => {
  try {
    await requireAdmin(req);
    if (!keyId || !secretKey || !videoBucket) throw new HttpError(500, 'UPLOAD_NOT_CONFIGURED');

    const body = await req.json().catch(() => ({}));
    const kind = String(body.kind ?? 'video');
    const contentType = String(body.contentType ?? '');
    const size = Number(body.size);

    if (!Number.isInteger(size) || size <= 0 || size > MAX_BYTES) throw new HttpError(400, 'BAD_SIZE');
    if (kind === 'video') {
      if (!VIDEO_TYPES[contentType]) throw new HttpError(400, 'BAD_CONTENT_TYPE');
    } else if (kind === 'poster' || kind === 'episode-cover') {
      if (!IMAGE_TYPES[contentType]) throw new HttpError(400, 'BAD_CONTENT_TYPE');
      if (!coversBucket) throw new HttpError(500, 'COVERS_NOT_CONFIGURED');
    } else {
      throw new HttpError(400, 'BAD_REQUEST');
    }

    const drama = await dramaOf(String(body.dramaId ?? ''));
    let key: string;
    if (kind === 'video') {
      const number = Number(body.episodeNumber);
      if (!Number.isInteger(number) || number < 1 || number > 9999) throw new HttpError(400, 'BAD_EPISODE_NUMBER');
      const stem = `ep-${String(number).padStart(3, '0')}`;
      key = `${await videoDir(drama.id, drama.title)}/${stem}.${VIDEO_TYPES[contentType]}`;
    } else if (kind === 'poster') {
      key = `covers/${slugify(drama.title)}/poster.${IMAGE_TYPES[contentType]}`;
    } else {
      const number = Number(body.episodeNumber);
      if (!Number.isInteger(number) || number < 1 || number > 9999) throw new HttpError(400, 'BAD_EPISODE_NUMBER');
      const stem = `ep-${String(number).padStart(3, '0')}`;
      key = `covers/${slugify(drama.title)}/${stem}.${IMAGE_TYPES[contentType]}`;
    }
    if (!SAFE_KEY.test(key)) throw new HttpError(400, 'BAD_KEY');

    const bucket = kind === 'video' ? videoBucket : coversBucket;
    const cacheControl = kind === 'video' ? CACHE.video : CACHE.image;
    const { url } = await presignPutUrl({
      endpoint, region, bucket, key,
      accessKeyId: keyId, secretAccessKey: secretKey,
      expiresInSeconds: expires,
      contentType, contentLength: size, cacheControl,
    });

    return json({
      url,
      // Content-Length браузер ставит сам (и запрещает задавать вручную)
      headers: { 'Content-Type': contentType, 'Cache-Control': cacheControl },
      key,
      // Each successful replacement gets a fresh cache key on the public CDN.
      ...(kind !== 'video' ? {
        publicUrl: publicCoverUrl(coversBaseUrl, key, crypto.randomUUID()),
      } : {}),
      expiresIn: expires,
    });
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    console.error('admin-upload', e);
    return json({ error: (e as Error).message }, status);
  }
}));
