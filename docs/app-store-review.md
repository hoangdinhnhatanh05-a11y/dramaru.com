# Tài khoản demo cho người duyệt App Store

App đăng nhập bằng **mã 6 số gửi qua email**. Người duyệt của Apple không đọc được hộp thư của chúng ta nên
không nhận được mã. Vì vậy cần một **tài khoản demo đăng nhập bằng email + mật khẩu** (nút phụ «Войти с
паролем» trong màn đăng nhập của app), có **VIP dài hạn** để người duyệt xem được mọi tập: bản iOS ở chế độ
"reader", không có nút mua nào.

Auth của Supabase luôn cho đăng nhập bằng email + mật khẩu khi email đã bật (không có cờ riêng). Vì vậy
database có trigger `only_demo_passwords` (migration `20261024001100_password_demo_only.sql`): mật khẩu của
mọi tài khoản **không** có `app_metadata.demo_account = true` bị xóa ngay khi được ghi. Người dùng thường chỉ
đăng nhập được bằng mã; kẻ xấu không thể đăng ký trước email của người khác kèm mật khẩu rồi chiếm tài khoản
khi chủ thật xác nhận email. Script dưới đây đánh dấu tài khoản là demo trước, rồi mới đặt mật khẩu.

| File | Dùng để |
| --- | --- |
| `backend/scripts/create-demo-account.mjs` | Tạo / cập nhật tài khoản demo qua Auth admin API, xác nhận email, cho VIP |
| `backend/package.json` → `npm run demo:account` | Lệnh chạy script trên |

## 1. Chọn email cho tài khoản demo

- Dùng một địa chỉ **thuộc tên miền của bạn** mà bạn đọc được, ví dụ `appreview@example.ru`.
  Ai đọc được hộp thư đó cũng đăng nhập được tài khoản này bằng mã, nên đừng dùng email chung chung.
- **Không** dùng email của người dùng thật. Script chỉ sửa tài khoản do chính nó tạo
  (`app_metadata.demo_account = true`); gặp email của người dùng khác thì dừng lại (trừ khi thêm `--force`).

## 2. Tạo tài khoản trên máy chủ

Chạy trên máy của bạn (cần Node.js 18+ và thư mục `backend/` đã `npm ci`), nối tới Kong của VM qua SSH tunnel
để khoá `SERVICE_ROLE_KEY` không đi qua Internet:

```bash
ssh -N -L 8000:127.0.0.1:8000 deploy@203.0.113.10 &      # Kong của VM -> http://127.0.0.1:8000 trên máy bạn
cd backend
SUPABASE_URL=http://127.0.0.1:8000 \
SUPABASE_SERVICE_ROLE_KEY='<SERVICE_ROLE_KEY trong deploy/.env>' \
SUPABASE_ANON_KEY='<ANON_KEY trong deploy/.env>' \
  npm run demo:account -- --email appreview@example.ru
```

Script in ra:

```
Đã tạo tài khoản demo 1b2c...
  Email:     appreview@example.ru
  Mật khẩu:  <20 ký tự chữ + số, chỉ in MỘT lần>
  VIP đến:   <hôm nay + 365 ngày>
  Số xu:     100
  Đăng nhập thử bằng mật khẩu: OK

Dán vào App Store Connect > App Review Information > Sign-In Information:
  User name: appreview@example.ru
  Password:  <mật khẩu>
```

Cất mật khẩu vào trình quản lý mật khẩu. Tuỳ chọn:

| Tuỳ chọn | Ý nghĩa |
| --- | --- |
| `--email E` | Email của tài khoản demo (hoặc biến `DEMO_EMAIL`) |
| `--password P` | Đặt mật khẩu cụ thể (ít nhất 12 ký tự). Bỏ trống thì script tự sinh |
| `--new-password` | Tài khoản đã có: sinh mật khẩu mới (đổi mật khẩu) |
| `--days N` | VIP đến hôm nay + N ngày (mặc định 365). Chạy lại không cộng dồn: hạn = muộn hơn trong (hạn hiện tại, hôm nay + N) |
| `--force` | Cho phép biến một tài khoản không do script tạo thành tài khoản demo (cẩn thận) |

Chạy lại bao nhiêu lần cũng an toàn: tài khoản đã có thì giữ nguyên mật khẩu (trừ khi có `--password` /
`--new-password`), xác nhận lại email, gia hạn VIP nếu sắp hết.

## 3. Điền vào App Store Connect

**App Store Connect → ứng dụng → phiên bản đang gửi duyệt → App Review Information**:

- Tick **Sign-in required**.
- **User name**: email demo. **Password**: mật khẩu script in ra.
- **Notes** (tiếng Anh, sửa tên nút cho đúng với bản app gửi duyệt):

```
The app starts with a guest account. Regular users sign in with a one-time code sent by email;
for review please use the demo account with a password:
Profile tab → "Войти" (Sign in) → "Войти с паролем" (Sign in with password) → enter the user name
and password above. The demo account has an active VIP pass, so every episode is unlocked.
The iOS app contains no purchases and no links to buy anything elsewhere.
```

Google Play Console cũng có mục **App content → App access** cho người duyệt: dùng chung tài khoản này được.

## 4. Sau khi duyệt xong

1. **Đổi mật khẩu** (mật khẩu đã nằm trong App Store Connect và có thể bị người khác thấy):
   ```bash
   SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... SUPABASE_ANON_KEY=... \
     npm run demo:account -- --email appreview@example.ru --new-password
   ```
   Lần gửi duyệt sau: chạy lại lệnh trên và dán mật khẩu mới vào App Store Connect.
2. Không mua xu / VIP bằng tiền thật cho tài khoản demo, không dùng nó làm tài khoản cá nhân.
3. Muốn xoá hẳn: Studio → Authentication → Users → tìm email → Delete user (ví, VIP, lịch sử xem bị xoá theo).
   Bình luận của người duyệt (nếu có) hiện tên `Зритель XXXXXX`, xoá trong Studio → Table Editor → `comments`.

## 5. Thử trên máy (Supabase chạy local)

```bash
cd backend
eval "$(npx supabase status -o env | grep -E '^(API_URL|ANON_KEY|SERVICE_ROLE_KEY)=')"
SUPABASE_URL=$API_URL SUPABASE_SERVICE_ROLE_KEY=$SERVICE_ROLE_KEY SUPABASE_ANON_KEY=$ANON_KEY \
  npm run demo:account -- --email appreview@example.ru
# đăng nhập như app (signInWithPassword):
curl -s -X POST "$API_URL/auth/v1/token?grant_type=password" -H "apikey: $ANON_KEY" \
  -H 'Content-Type: application/json' -d '{"email":"appreview@example.ru","password":"<mật khẩu>"}'
```

Kết quả có `access_token`, `"is_anonymous": false`; `rpc/get_my_wallet` với token đó trả `"is_vip": true`.
