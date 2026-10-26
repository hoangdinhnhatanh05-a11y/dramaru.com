// Nhập phim và tập hàng loạt từ file CSV vào Supabase.
//
//   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... \
//     node scripts/import-csv.mjs --dramas phim.csv --episodes tap.csv
//
// Mẫu file: import-templates/dramas.csv và import-templates/episodes.csv.
// Chạy lại nhiều lần không bị trùng: phim được nhận theo tên, tập theo (phim, số tập).
// Khóa service role có toàn quyền database: chỉ dùng trên máy của bạn, không đưa vào app.
//
// Video của tập: cột video_path = đường dẫn file trong bucket Yandex Object Storage
// (vd. videos/taynaya-zhena/ep-001.mp4, do scripts/upload-videos.mjs tạo), server tự ký link CDN.
// Cột video_url = link phát trực tiếp (.mp4/.m3u8) ở nơi khác. Mỗi tập cần ít nhất một trong hai.

import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { createClient } from '@supabase/supabase-js';

function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = '';
  let quoted = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (quoted) {
      if (c === '"' && text[i + 1] === '"') { field += '"'; i++; }
      else if (c === '"') quoted = false;
      else field += c;
    } else if (c === '"') quoted = true;
    else if (c === ',') { row.push(field); field = ''; }
    else if (c === '\n' || c === '\r') {
      if (c === '\r' && text[i + 1] === '\n') i++;
      row.push(field); field = '';
      if (row.some((f) => f.trim() !== '')) rows.push(row);
      row = [];
    } else field += c;
  }
  row.push(field);
  if (row.some((f) => f.trim() !== '')) rows.push(row);
  const [header, ...data] = rows;
  const keys = header.map((h) => h.trim().replace(/^﻿/, ''));
  // NFC: chữ có dấu gõ trên macOS có thể ở dạng tách dấu, chuẩn hóa để tên phim luôn khớp nhau
  return data.map((r) => Object.fromEntries(keys.map((k, i) => [k, (r[i] ?? '').trim().normalize('NFC')])));
}

const arg = (name) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : undefined;
};
const intOr = (value, fallback) => (value === '' || value == null ? fallback : parseInt(value, 10));
const yes = (value) => ['1', 'true', 'yes', 'có', 'co', 'x'].includes((value ?? '').toLowerCase());
const orientation = (value) => (['1', 'ngang', 'horizontal'].includes((value ?? '').toLowerCase()) ? 1 : 0);
// chạy qua "npm run import -- ..." thì đường dẫn file tính từ thư mục bạn đang đứng
const inputFile = (path) => resolve(process.env.INIT_CWD || process.cwd(), path);
// cùng quy tắc với ràng buộc episodes_video_path_check trong database
const SAFE_VIDEO_PATH = /^[A-Za-z0-9_-][A-Za-z0-9._-]*(\/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$/;

const url = process.env.SUPABASE_URL;
const key = process.env.SUPABASE_SERVICE_ROLE_KEY ?? process.env.SUPABASE_SECRET_KEY;
if (!url || !key || (!arg('dramas') && !arg('episodes'))) {
  console.error('Cách dùng: SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/import-csv.mjs --dramas phim.csv --episodes tap.csv');
  process.exit(1);
}
const db = createClient(url, key, { auth: { persistSession: false } });

async function dramaIdByTitle(title) {
  const { data, error } = await db.from('dramas').select('id').eq('title', title).limit(1);
  if (error) throw error;
  return data[0]?.id;
}

if (arg('dramas')) {
  const rows = parseCsv(readFileSync(inputFile(arg('dramas')), 'utf8'));
  for (const r of rows) {
    if (!r.title) continue;
    const values = {
      title: r.title,
      description: r.description ?? '',
      cover_url: r.cover_url || null,
      orientation: orientation(r.orientation),
      free_episodes: intOr(r.free_episodes, 5),
      episode_price: intOr(r.episode_price, 10),
      tags: (r.tags ?? '').split('|').map((t) => t.trim()).filter(Boolean),
      sections: yes(r.banner) ? ['banner'] : [],
      sort_order: intOr(r.sort_order, 0),
    };
    // nhãn tuổi 436-ФЗ: 0, 6, 12, 16 hoặc 18 (để trống = giữ mặc định 16 của dịch vụ)
    if (r.age_rating) {
      const age = intOr(String(r.age_rating).replace('+', ''), NaN);
      if (![0, 6, 12, 16, 18].includes(age)) throw new Error(`age_rating không hợp lệ: ${r.age_rating} (${r.title})`);
      values.age_rating = age;
    }
    // phim nhiều phần: các phần cùng bộ có chung season_group, season_number = 1, 2, ...
    if (r.season_group !== undefined) values.season_group = r.season_group || null;
    if (r.season_number !== undefined) values.season_number = r.season_number ? intOr(r.season_number, null) : null;
    // ngày ra mắt (YYYY-MM-DD) quyết định nhãn «Новинка» và thứ tự "Mới ra mắt";
    // để trống thì phim mới giữ thời điểm nhập, phim cũ giữ nguyên ngày cũ
    if (r.released_at) {
      const released = new Date(r.released_at);
      if (Number.isNaN(released.getTime())) throw new Error(`released_at không hợp lệ: ${r.released_at} (${r.title})`);
      values.created_at = released.toISOString();
    }
    const id = await dramaIdByTitle(r.title);
    const { error } = id
      ? await db.from('dramas').update(values).eq('id', id)
      : await db.from('dramas').insert(values);
    if (error) throw error;
    console.log(`${id ? 'Cập nhật' : 'Thêm'} phim: ${r.title}`);
  }
}

if (arg('episodes')) {
  const rows = parseCsv(readFileSync(inputFile(arg('episodes')), 'utf8'));
  const ids = new Map();
  const batch = [];
  for (const r of rows) {
    const videoPath = (r.video_path ?? '').replace(/^\/+/, '');
    if (!r.drama_title || (!r.video_url && !videoPath)) continue;
    if (videoPath && !SAFE_VIDEO_PATH.test(videoPath)) {
      console.error(`Bỏ qua tập ${r.episode_number} của "${r.drama_title}": video_path "${r.video_path}" `
        + "chỉ được có chữ Latinh, số, '.', '_', '-' và '/'");
      continue;
    }
    if (!ids.has(r.drama_title)) ids.set(r.drama_title, await dramaIdByTitle(r.drama_title));
    const dramaId = ids.get(r.drama_title);
    if (!dramaId) {
      console.error(`Bỏ qua tập ${r.episode_number}: chưa có phim "${r.drama_title}" (thêm vào file phim trước)`);
      continue;
    }
    batch.push({
      drama_id: dramaId,
      episode_number: intOr(r.episode_number, 1),
      video_url: r.video_url || null,
      video_path: videoPath || null,
      cover_url: r.cover_url || null,
      duration_seconds: r.duration_seconds ? Number(r.duration_seconds) : null,
      title: r.title || null,
    });
  }
  for (let i = 0; i < batch.length; i += 500) {
    const { error } = await db.from('episodes')
      .upsert(batch.slice(i, i + 500), { onConflict: 'drama_id,episode_number' });
    if (error) throw error;
  }
  console.log(`Đã nhập ${batch.length} tập`);
}
