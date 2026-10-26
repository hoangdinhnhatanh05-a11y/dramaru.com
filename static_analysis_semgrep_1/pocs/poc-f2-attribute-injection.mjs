// PoC xác minh F2 — "Biến template không ngoặc {{{BODY_ATTRS}}} → chèn attribute/XSS" (layout.html:18)
//
// Câu hỏi: có đầu vào nào của kẻ tấn công chảy tới {{{BODY_ATTRS}}} mà thoát ra ngoài
// attribute của <body> không?
//
// Luồng thật (web/build.mjs):
//   body attr ← PAGES (hằng số dựng sẵn trong build script, dòng 47-48)
//   attrs     = Object.entries(body).map(([k,v]) => ` ${k}="${esc(v)}"`)   (dòng 354)
//   esc       escape cả  & < > " '                                        (dòng 126-127)
//   {{{BODY_ATTRS}}} chèn raw — nhưng giá trị đã ngoặc + escape từ lúc build.
// Toàn bộ diễn ra lúc BUILD trên máy nhà phát triển; site chạy là file tĩnh.
//
// PoC này (1) khẳng định esc dùng ở đây đúng là esc thật trong build.mjs (đối chiếu
// từng ký tự source), (2) bắn payload attribute-injection qua đúng pipeline đó,
// (3) khẳng định mọi nguồn body attr trong build.mjs là hằng số.
//
// Chạy:  node static_analysis_semgrep_1/pocs/poc-f2-attribute-injection.mjs

import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const WEB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../web');
const buildSrc = readFileSync(path.join(WEB, 'build.mjs'), 'utf8');

// esc copy NGUYÊN VĂN từ build.mjs — và PoC tự kiểm tra nó còn khớp source thật;
// nếu ai sửa esc trong build.mjs, dòng assert dưới sẽ hét lên thay vì im lặng.
const ESC_SOURCE = `const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (ch) => (
  { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[ch]));`;
if (!buildSrc.includes(ESC_SOURCE)) {
  console.error('FATAL: esc trong build.mjs đã đổi — PoC này lỗi thời, xem lại build.mjs:126');
  process.exit(2);
}
// dựng hàm từ đúng biểu thức đã đối chiếu nguyên văn ở trên (bỏ phần "const esc = " và ";")
const esc = (0, eval)(`(${ESC_SOURCE.replace(/^const esc = /, '').replace(/;$/, '')})`);

// Đúng pipeline build.mjs:354: ` ${k}="${esc(v)}"`
const attrs = (body) => Object.entries(body).map(([k, v]) => ` ${k}="${esc(v)}"`).join('');

const attacks = [
  ['data-pay-mode', 'success" onmouseover="alert(1)'],
  ['data-pay-mode', '"><img src=x onerror=alert(1)>'],
  ['data-x', "' onfocus=alert(1) autofocus tabidx=1 x='"],
  ['data-x', '\\"><svg onload=alert(1)>'],
];

let escaped = true;
console.log('payload bắn vào giá trị attribute (giả lập kẻ tấn công kiểm soát value):');
for (const [k, v] of attacks) {
  const out = attrs({ [k]: v });
  const html = `<body${out}>`;
  // attribute được coi là an toàn nếu trong phần chèn không còn dấu " thô để thoát ra ngoài
  const injected = ` ${k}="`;
  const value = out.slice(injected.length, out.length - 1);
  const ok = !value.includes('"');
  if (!ok) escaped = false;
  console.log(`  input : ${JSON.stringify(v)}`);
  console.log(`  output: ${html}`);
  console.log(`  dấu " thô còn trong value: ${value.includes('"') ? 'CÓ — THOÁT ĐƯỢC' : 'không (đã thành &quot;)'} → ${ok ? 'BLOCKED' : '*** LỖI ***'}\n`);
}

// Nguồn body attr trong build.mjs: chỉ 2 literal — không có đường nào từ config/runtime
const bodySources = [...buildSrc.matchAll(/body:\s*\{[^}]*\}/g)].map((m) => m[0]);
console.log('mọi nguồn body attr trong build.mjs (PAGES, dòng 47-48):');
for (const s of bodySources) console.log(`  ${s}`);

if (!escaped) {
  console.error('\nTRUE POSITIVE: payload thoát ra ngoài attribute.');
  process.exit(1);
}
if (bodySources.some((s) => !/data-pay-mode/.test(s))) {
  console.error('\nCẢNH BÁO: có nguồn body attr mới không phải hằng số đã biết — review lại.');
  process.exit(1);
}
console.log('\nVERDICT F2: FALSE POSITIVE — giá trị build-time hằng số + esc() escape dấu " ; không có đầu vào runtime của kẻ tấn công.');
