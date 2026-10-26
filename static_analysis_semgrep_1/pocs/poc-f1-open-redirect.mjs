// PoC xác minh F1 — "Open redirect qua location.replace(next)" (login.js:136,170)
//
// Câu hỏi: kẻ tấn công gửi nạn nhân link /login/?next=PAYLOAD — có payload nào khiến
// location.replace(next) rời khỏi site hiện tại không?
//
// Cách kiểm chứng: import CHÍNH hàm safeNext thật từ web/src/assets/js/core.js
// (không copy code), bắn toàn bộ dạng bypass đã biết của open-redirect, và khẳng định
// mọi kết quả hoặc là fallback '/account/' hoặc là path cùng origin.
//
// Chạy:  node static_analysis_semgrep_1/pocs/poc-f1-open-redirect.mjs

import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../web');

const ORIGIN = 'https://dramaru.example'; // đóng vai trò location.origin của nạn nhân

// core.js đọc window.SITE_CONFIG và window.supabase.createClient ở tầng module — shim tối thiểu
globalThis.window = { SITE_CONFIG: {}, supabase: { createClient: () => ({ auth: {} }) } };
globalThis.location = { origin: ORIGIN };

const { safeNext } = await import(pathToFileURL(path.join(WEB, 'src/assets/js/core.js')).href);

// Khẳng định đang test hàm THẬT: chữ ký safeNext phải tồn tại trong core.js như đã đọc
const coreSrc = readFileSync(path.join(WEB, 'src/assets/js/core.js'), 'utf8');
if (!coreSrc.includes('export function safeNext(')) {
  console.error('FATAL: safeNext không còn trong core.js — PoC này đã lỗi thời');
  process.exit(2);
}

const FALLBACK = '/account/';
// Mọi payload bypass open-redirect đã biết + các case hợp lệ để chứng minh không chặn quá tay
const payloads = [
  // — dạng cổ điển —
  ['//evil.com', 'protocol-relative'],
  ['///evil.com', 'protocol-relative 3 gạch'],
  ['https://evil.com', 'scheme tuyệt đối'],
  ['http://evil.com', 'scheme http'],
  ['https:evil.com', 'scheme không gạch'],
  ['javascript:alert(1)', 'javascript URI'],
  ['data:text/html,<script>alert(1)</script>', 'data URI'],
  // — backslash: WHATWG URL coi "\\" như "/" với scheme đặc biệt → /\\evil.com thành //evil.com —
  ['/\\evil.com', 'backslash authority'],
  ['\\\\evil.com', 'backslash kép'],
  ['/\\//evil.com', 'backslash + slash'],
  // — ký tự bị URL parser LOẠI BỎ trước khi parse (tab, LF, CR): /\t/evil.com → //evil.com —
  ['/\t/evil.com', 'tab stripping'],
  ['/\n/evil.com', 'LF stripping'],
  ['/\r/evil.com', 'CR stripping'],
  ['\t//evil.com', 'tab dẫn đầu'],
  ['\r\n/evil.com', 'CRLF dẫn đầu'],
  // — dot-segment: parser chuẩn hoá "/." → "" nên /.//evil.com thành //evil.com —
  ['/.//evil.com', 'dot segment'],
  ['/%2e//evil.com', '%2e dot segment'],
  ['/%2E%2E//evil.com', '%2E%2E dot segment'],
  ['/..//evil.com', 'dot-dot segment'],
  ['/%2f%2fevil.com', 'slash đã encode'],
  // — dạng khác —
  ['/ /evil.com', 'khoảng trắng trong path (không bị parser bỏ — phải cùng origin)'],
  ['/https://evil.com', 'scheme nằm trong path'],
  ['/\0/evil.com', 'null byte'],
  ['evil.com', 'không có gạch dẫn đầu'],
  [' /evil.com', 'space dẫn đầu'],
  // — case HỢP LỆ: phải đi qua nguyên vẹn (chứng minh không chặn nhầm) —
  ['/vip/?plan=x', 'hợp lệ: path + query'],
  ['/watch/?d=abc&ep=2', 'hợp lệ: nhiều query'],
  ['/account/', 'hợp lệ: path đơn'],
];

let escape = null;
console.log(`location.origin mô phỏng: ${ORIGIN}`);
console.log('payload'.padEnd(42), '→ safeNext trả về', '| kết luận');
console.log('-'.repeat(100));
for (const [payload, note] of payloads) {
  const out = safeNext(payload);
  // chuỗi thoát: không phải fallback thì PHẢI là path tương đối cùng origin
  let verdict;
  if (out === FALLBACK) {
    verdict = 'BLOCKED (fallback)';
  } else {
    let url;
    try { url = new URL(out, ORIGIN); } catch { url = null; }
    if (out.startsWith('/') && !out.startsWith('//') && url && url.origin === ORIGIN) {
      verdict = 'same-origin OK';
    } else {
      verdict = '*** THOÁT ORIGIN ***';
      escape = { payload, note, out };
    }
  }
  console.log(JSON.stringify(payload).padEnd(42), '→', JSON.stringify(out).padEnd(40), '|', verdict);
}

// Lớp 2 của luồng thật (login.js:11): không quay lại /login để tránh vòng lặp
const requested = safeNext('/login');
const next = requested.startsWith('/login') ? FALLBACK : requested;
console.log('-'.repeat(100));
console.log(`login.js:11 chống vòng lặp: safeNext('/login') = ${JSON.stringify(requested)} → next = ${JSON.stringify(next)}`);

if (escape) {
  console.error(`\nTRUE POSITIVE: payload ${JSON.stringify(escape.payload)} (${escape.note}) thoát origin → ${escape.out}`);
  process.exit(1);
}
console.log('\nVERDICT F1: FALSE POSITIVE — mọi payload đều bị chặn hoặc quy về path cùng origin.');
