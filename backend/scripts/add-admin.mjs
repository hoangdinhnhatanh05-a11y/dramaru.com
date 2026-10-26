// Cấp quyền quản trị cho một tài khoản (bảng admin_users, xem migration
// 20261025000200_admin_panel.sql). Ai được cấp sẽ đăng nhập ở /admin/ bằng email + mã 6 số
// như người xem thường. Không có cách nào tự cấp: chỉ script này với khóa service role.
//
//   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... node scripts/add-admin.mjs --email you@example.ru
//   ... add-admin.mjs --email you@example.ru --remove      thu hồi quyền
//
// Tài khoản chưa có thì tạo luôn (email đã xác nhận, không mật khẩu): lần đầu vào /admin/
// người đó nhập email, nhận mã 6 số và đăng nhập. Tài khoản đã có (kể cả người dùng thật)
// giữ nguyên, chỉ thêm dòng admin_users.

import { createClient } from '@supabase/supabase-js';

const arg = (name) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : undefined;
};

const url = (process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const key = process.env.SUPABASE_SERVICE_ROLE_KEY ?? process.env.SUPABASE_SECRET_KEY;
const email = (arg('email') ?? '').trim().toLowerCase();
const remove = process.argv.includes('--remove');

if (!url || !key || !email) {
  console.error('Cách dùng: SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... \n'
    + '  node scripts/add-admin.mjs --email you@example.ru [--remove]');
  process.exit(1);
}
if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
  console.error(`Email không hợp lệ: ${email}`);
  process.exit(1);
}

// Khóa service role có toàn quyền database: chỉ dùng trên máy của bạn, không đưa vào app.
const admin = createClient(url, key, { auth: { persistSession: false } });

// auth.admin.listUsers không lọc theo email được nên duyệt từng trang
async function findUser() {
  let page = 1;
  for (;;) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 200 });
    if (error) throw error;
    const found = data.users.find((u) => (u.email ?? '').toLowerCase() === email);
    if (found) return found;
    if (data.users.length < 200 || page >= Math.max(1, Math.ceil((data.total ?? 0) / 200))) return null;
    page++;
  }
}

const user = await findUser();
if (remove) {
  if (!user) {
    console.log(`Không có tài khoản ${email}: không có gì để thu hồi.`);
    process.exit(0);
  }
  const { error } = await admin.from('admin_users').delete().eq('user_id', user.id);
  if (error) {
    console.error(`Lỗi: ${error.message}`);
    process.exit(1);
  }
  console.log(`Đã thu hồi quyền quản trị của ${email}.`);
  process.exit(0);
}

let target = user;
if (!target) {
  const { data: created, error } = await admin.auth.admin.createUser({
    email,
    email_confirm: true,
    // không mật khẩu: đăng nhập bằng mã 6 số gửi tới email
    app_metadata: { admin_panel: true },
  });
  if (error) {
    console.error(`Không tạo được tài khoản: ${error.message}`);
    process.exit(1);
  }
  console.log(`Đã tạo tài khoản ${email} (đăng nhập bằng mã gửi tới email).`);
  target = created.user;
} else if (!target.email_confirmed_at) {
  await admin.auth.admin.updateUserById(target.id, { email_confirm: true });
}

const { error } = await admin.from('admin_users').upsert({ user_id: target.id });
if (error) {
  console.error(`Lỗi ghi admin_users: ${error.message}`);
  process.exit(1);
}
console.log(`Đã cấp quyền quản trị cho ${email}. Mở /admin/ và đăng nhập bằng email này.`);
