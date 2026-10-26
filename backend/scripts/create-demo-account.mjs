// Tạo (hoặc cập nhật) tài khoản demo đăng nhập bằng email + MẬT KHẨU cho người duyệt App Store:
// người duyệt không đọc được hộp thư của chúng ta nên không nhận được mã 6 số qua email.
// Tài khoản có email đã xác nhận và VIP dài hạn để xem được mọi tập (app iOS không có nút mua).
//
//   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... \
//     node scripts/create-demo-account.mjs --email review@example.ru [--password ...] [--days 365]
//
// Chạy lại nhiều lần vẫn an toàn:
//   - chưa có tài khoản: tạo mới, mật khẩu = --password hoặc tự sinh (in ra một lần);
//   - đã có: giữ nguyên mật khẩu (trừ khi có --password hoặc --new-password), xác nhận email,
//     hạn VIP = muộn hơn trong (hạn hiện tại, hôm nay + --days), không cộng dồn.
// Chỉ sửa tài khoản do chính script này tạo (app_metadata.demo_account = true); email của người
// dùng thật thì dừng lại, trừ khi thêm --force.
// Có SUPABASE_ANON_KEY thì script thử đăng nhập bằng mật khẩu để chắc chắn người duyệt vào được.
// Hướng dẫn và nội dung dán vào App Store Connect: docs/app-store-review.md
// Khóa service role có toàn quyền database: chỉ dùng trên máy của bạn, không đưa vào app.

import { randomInt } from 'node:crypto';

const arg = (name) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : undefined;
};
const flag = (name) => process.argv.includes(`--${name}`);

const url = (process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const key = process.env.SUPABASE_SERVICE_ROLE_KEY ?? process.env.SUPABASE_SECRET_KEY;
const anonKey = process.env.SUPABASE_ANON_KEY;
const email = (arg('email') ?? process.env.DEMO_EMAIL ?? '').trim().toLowerCase();
const givenPassword = arg('password') ?? process.env.DEMO_PASSWORD;
const days = parseInt(arg('days') ?? process.env.DEMO_VIP_DAYS ?? '365', 10);

if (!url || !key || !email) {
  console.error('Cách dùng: SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... '
    + 'node scripts/create-demo-account.mjs --email review@example.ru [--password ...] [--days 365] '
    + '[--new-password] [--force]');
  process.exit(1);
}
if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
  console.error(`Email không hợp lệ: ${email}`);
  process.exit(1);
}
if (!Number.isInteger(days) || days < 1 || days > 3650) {
  console.error('--days phải là số ngày từ 1 đến 3650');
  process.exit(1);
}
if (givenPassword !== undefined && givenPassword.length < 12) {
  console.error('Mật khẩu demo phải dài ít nhất 12 ký tự (hoặc bỏ --password để script tự sinh)');
  process.exit(1);
}

// 20 ký tự chữ + số, bỏ các ký tự dễ nhầm (0/O, 1/l/I) vì người duyệt gõ tay
function generatePassword() {
  const letters = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ';
  const digits = '23456789';
  const all = letters + digits;
  for (;;) {
    let p = '';
    for (let i = 0; i < 20; i++) p += all[randomInt(all.length)];
    if (/[a-z]/.test(p) && /[A-Z]/.test(p) && /[0-9]/.test(p)) return p;
  }
}

async function call(method, path, body, apiKey = key, bearer = key) {
  const res = await fetch(`${url}${path}`, {
    method,
    headers: {
      apikey: apiKey,
      Authorization: `Bearer ${bearer}`,
      'Content-Type': 'application/json',
      Prefer: 'return=representation',
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  let data;
  try { data = text ? JSON.parse(text) : null; } catch { data = text; }
  if (!res.ok) {
    const message = data?.msg ?? data?.message ?? data?.error_description ?? data?.error ?? text;
    throw new Error(`${method} ${path.split('?')[0]}: HTTP ${res.status} ${message}`);
  }
  return data;
}

// Auth admin API lọc theo một phần email; so khớp đúng email ở đây
async function findUser() {
  for (let page = 1; ; page++) {
    const data = await call('GET',
      `/auth/v1/admin/users?filter=${encodeURIComponent(email)}&page=${page}&per_page=100`);
    const users = data?.users ?? [];
    const user = users.find((u) => (u.email ?? '').toLowerCase() === email);
    if (user || users.length < 100) return user;
  }
}

let user = await findUser();
let password = givenPassword;
let created = false;

// Database chỉ giữ mật khẩu của tài khoản có app_metadata.demo_account = true (trigger
// only_demo_passwords, migration 20261024001100): đánh dấu demo trước, đặt mật khẩu bằng một lệnh
// riêng sau đó (Auth ghi mật khẩu trước app_metadata khi cả hai nằm trong cùng một lệnh).
if (!user) {
  password ??= generatePassword();
  user = await call('POST', '/auth/v1/admin/users', {
    email,
    email_confirm: true,
    app_metadata: { demo_account: true },
  });
  created = true;
} else {
  if (user.app_metadata?.demo_account !== true && !flag('force')) {
    console.error(`${email} là tài khoản không do script này tạo (có thể là người dùng thật). `
      + 'Dùng email khác, hoặc thêm --force nếu chắc chắn muốn biến nó thành tài khoản demo.');
    process.exit(1);
  }
  if (password === undefined && flag('new-password')) password = generatePassword();
  user = await call('PUT', `/auth/v1/admin/users/${user.id}`, {
    email_confirm: true,
    app_metadata: { ...(user.app_metadata ?? {}), demo_account: true },
    ban_duration: 'none',
  });
}
if (user.app_metadata?.demo_account !== true) {
  throw new Error(`Tài khoản ${user.id} chưa có app_metadata.demo_account = true`);
}
if (password !== undefined) {
  user = await call('PUT', `/auth/v1/admin/users/${user.id}`, { password });
}
if (user.is_anonymous) throw new Error(`Tài khoản ${user.id} vẫn là ẩn danh`);

// VIP: hạn mới = muộn hơn trong (hạn hiện tại, hôm nay + days), chạy lại không cộng dồn
const [profile] = await call('GET',
  `/rest/v1/profiles?id=eq.${user.id}&select=vip_until,coins,display_name`);
if (!profile) throw new Error(`Tài khoản ${user.id} không có hồ sơ (bảng profiles)`);
const target = new Date(Date.now() + days * 86400 * 1000);
const current = profile.vip_until ? new Date(profile.vip_until) : null;
const vipUntil = current && current > target ? current : target;
const [updated] = await call('PATCH', `/rest/v1/profiles?id=eq.${user.id}`,
  { vip_until: vipUntil.toISOString() });

// thử đăng nhập đúng như app (email + mật khẩu)
let signInChecked = false;
if (anonKey && password !== undefined) {
  const session = await call('POST', '/auth/v1/token?grant_type=password',
    { email, password }, anonKey, anonKey);
  if (session?.user?.id !== user.id) throw new Error('Đăng nhập thử trả về tài khoản khác');
  signInChecked = true;
}

console.log(`${created ? 'Đã tạo' : 'Đã cập nhật'} tài khoản demo ${user.id}`);
console.log(`  Email:     ${email}`);
console.log(`  Mật khẩu:  ${password ?? '(giữ nguyên mật khẩu cũ; thêm --new-password để đổi)'}`);
console.log(`  VIP đến:   ${updated.vip_until}`);
console.log(`  Số xu:     ${updated.coins}`);
if (signInChecked) console.log('  Đăng nhập thử bằng mật khẩu: OK');
else if (!anonKey) console.log('  (đặt SUPABASE_ANON_KEY để script thử đăng nhập bằng mật khẩu)');
if (password !== undefined) {
  console.log('\nDán vào App Store Connect > App Review Information > Sign-In Information:');
  console.log(`  User name: ${email}`);
  console.log(`  Password:  ${password}`);
}
