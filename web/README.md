# Trang web DramaRU (tiếng Nga): xem phim và mua VIP

Tình trạng bản trên server mới và những dữ liệu cần bổ sung trước khi mở bán:
[website preview 01/11/2026](../deploy/website-preview.md).

Trang web tĩnh: HTML, CSS, JavaScript thuần. Không có code chạy trên máy chủ của riêng nó: đăng nhập
bằng email, tạo đơn T-Kassa, bật VIP đều do backend Supabase làm (`backend/`). Trên máy chủ, Caddy phục vụ
các file trong `web/dist`.

Không cần Python hay PHP. Node.js chỉ chạy trên máy bạn, để xem thử (`serve.mjs`) và để **build**:
điền cấu hình vào các trang, chuyển văn bản pháp lý
`docs/legal/ru/*.md` thành trang HTML, chép thư viện `supabase-js` vào trang (không tải gì từ CDN nước
ngoài lúc chạy, vì ở Nga các CDN đó bị bóp băng thông). Thư viện phát HLS (`hls.js`) cũng được chép vào trang như vậy.

## Các trang

| Đường dẫn | Nội dung |
|---|---|
| `/` | Trang chủ kiểu ReelShort. Điện thoại: lưới 3 cột «Популярное», không banner. Máy tính: banner tự chuyển + hàng Топ-10. Sau đó hàng Новинки / Рекомендуем; tag chỉ hiển thị trong bộ lọc Жанры |
| `/catalog/` | Жанры: lọc theo thể loại, sắp xếp Рекомендуем / Новинки (`?sort=new`) / Популярные (`?sort=top`) |
| `/drama/?id=…` | Trang phim: bìa, mô tả, nút «♡ В мой список», «Продолжить: серия N» (kể cả tập 1), nút chuyển «Сезон 1 · Сезон 2» nếu phim có nhiều phần, danh sách tập (tập khóa có biểu tượng), phim tương tự |
| `/watch/?id=…&ep=N` | Xem tập trên web, tự sang tập sau; tập khóa hiện «доступна с ВИП-доступом». Hết bộ hiện «Вы посмотрели все серии!», xem lại từ đầu và tối đa 6 phim gợi ý. Có nút báo lỗi gửi riêng vào admin. Tạm dừng mở được bảng chi tiết và phim tương tự |
| `/search/` | Tìm theo tên hoặc thể loại |
| `/my/` | «Моё»: «Продолжить просмотр» (xem tiếp đúng tập và giây đang xem) và «Мой список» (phim đã bấm ♡). Dùng chung với app |
| `/vip/` | Chọn gói VIP, nút «Оплатить» → trang thanh toán của T-Bank |
| `/login/` | Đăng nhập bằng email và mã gửi qua thư (không mật khẩu); ô đồng ý xử lý dữ liệu (bắt buộc), ô nhận tin (tùy chọn) |
| `/account/` | Email, hạn VIP, lịch sử thanh toán, đăng xuất, xóa tài khoản |
| `/pay/success/`, `/pay/fail/` | T-Bank đưa người mua về đây; trang hỏi máy chủ trạng thái đơn |
| `/support/` | Câu hỏi thường gặp, liên hệ |
| `/terms/`, `/privacy/`, `/consent/`, `/recommendations/`, `/age-rating/` | Văn bản pháp lý |
| `/doc/...` | Bản **dành cho app iOS**: cùng văn bản pháp lý và trang Помощь nhưng không có menu, không có link tới trang mua (quy định App Store cho app "reader") |

**Link cho app iOS** (`app/env/prod.json`) và App Store Connect:

- `TERMS_URL` = `https://<tên miền>/doc/terms/`, `PRIVACY_URL` = `https://<tên miền>/doc/privacy/`
- Support URL trên App Store Connect: `https://<tên miền>/doc/support/`
- Privacy Policy URL trên App Store Connect: `https://<tên miền>/doc/privacy/`
- `IOS_ACCOUNT_LINK_URL` (chỉ khi Apple đã cấp External Link Account Entitlement): `https://<tên miền>/account/`

**Link cho T-Kassa** (`TKASSA_SUCCESS_URL` / `TKASSA_FAIL_URL` của máy chủ functions):
`https://<tên miền>/pay/success/?order={orderId}` và `https://<tên miền>/pay/fail/?order={orderId}`.

## Chạy thử trên máy

Cần backend đang chạy (`cd backend && npm run start` và `npm run functions`).

```bash
cd web
npm ci --ignore-scripts
npm run build      # không có web/config.json: tự lấy địa chỉ và khóa của Supabase trên máy
npm run serve      # mở http://127.0.0.1:8080
```

**Phim demo để xem thử trang** (chỉ trên máy, không đưa lên mạng):

```bash
node scripts/demo.mjs media     # cắt 15 đoạn video dọc 9:16 bằng ffmpeg vào web/demo-media/ (~35 MB)
node scripts/demo.mjs data      # thêm 14 phim «[Демо] …» (~200 tập) vào database trên máy
node scripts/demo.mjs promote   # cho phim demo lên banner, có lượt xem, nhãn «Новинка»
node scripts/demo.mjs remove    # xóa toàn bộ phim «[Демо]»
```

Video cắt từ phim mở của Blender Foundation (Tears of Steel, Big Buck Bunny, giấy phép CC BY 3.0).
Mở trang bằng `http://127.0.0.1:8080` (không phải `localhost`): video demo nằm cùng địa chỉ với trang.

Trên máy, thư không gửi ra ngoài: mã đăng nhập nằm trong Mailpit http://127.0.0.1:54324. Bấm «Оплатить» sẽ
thành công ngay (chế độ `TKASSA_DEV_AUTOCONFIRM`), không mở trang T-Bank.

### Thử thanh toán T-Bank DEMO với OTP qua Yandex

Đặt khóa và mật khẩu DEMO trong `backend/supabase/functions/.env.tkassa-demo` theo
[hướng dẫn T-Kassa](../docs/payments-tkassa.md#bản-demo-đang-thử-với-dramaru).
Trong `backend/`, chạy `npm run stop` nếu stack thường đang chạy, sau đó chạy
`npm run web:demo`. Lệnh này khởi động Supabase local với các cổng chỉ mở trên
loopback, dùng cấu hình SMTP Yandex từ `~/.config/dramaru.com/.env` và tắt Mailpit.
Dùng `DRAMARU_SMTP_ENV_FILE` nếu bản cấu hình SMTP đã lưu nằm ở đường dẫn khác.

Trong `web/`, chạy `npm run build:demo` rồi `npm run serve`. Mở
`http://127.0.0.1:8080/vip/`, lấy OTP từ hộp thư của địa chỉ vừa nhập, chọn gói và
bấm «Оплатить». Checkout chỉ mở khi backend báo chế độ DEMO. Đơn bắt đầu ở trạng
thái chờ sau khi `Init` trả link thanh toán của T-Bank.

## Cấu hình (`web/config.json`, mẫu `config.example.json`)

| Khóa | Ý nghĩa |
|---|---|
| `SITE_URL` | Tên miền trang web, ví dụ `https://example.ru` (không có `/` ở cuối) |
| `SUPABASE_URL` | Địa chỉ API, ví dụ `https://api.example.ru` |
| `SUPABASE_ANON_KEY` | Khóa **công khai** (anon / publishable). Build **từ chối** khóa `service_role` / `sb_secret_` |
| `VIDEO_ORIGINS` | Tên miền CDN phát video, ví dụ `["https://video.example.ru"]`. Trình duyệt chỉ được tải video từ các tên miền này (CSP) |
| `APP_NAME` | Tên app, hiện ở đầu trang và trong văn bản pháp lý |
| `APP_STORE_URL`, `RUSTORE_URL` | Link tải app; để trống thì hiện «Скоро в App Store» |
| `AGE_MARK` | Ký hiệu tuổi chung, ví dụ `16+` |
| `SUPPORT_EMAIL`, `SUPPORT_HOURS` | Liên hệ hỗ trợ |
| `SELLER_NAME`, `SELLER_INN`, `SELLER_OGRNIP`, `SELLER_ADDRESS` | Thông tin ИП ở chân trang (T-Bank và luật bảo vệ người tiêu dùng yêu cầu) |
| `SELL_COINS` | `false`: chỉ bán VIP. `true`: bán thêm gói xu (xu không dùng được trên iOS) |
| `CHECKOUT_ENABLED` | `false` mặc định: hiển thị trang VIP chưa mở bán, không khởi tạo thanh toán. Khi mở bán cần bật đồng thời `TKASSA_CHECKOUT_ENABLED=true` trên server |
| `RESEND_SECONDS` | Thời gian chờ trước khi gửi lại mã (khớp giới hạn gửi thư của máy chủ) |
| `OTP_LENGTH` | Số chữ số của mã đăng nhập (khớp `otp_length` / `MAILER_OTP_LENGTH` của Auth, mặc định 6) |

Mọi thứ trong file này đều **công khai** với người xem. Không bao giờ đặt mật khẩu terminal T-Bank,
khóa `service_role` hay mật khẩu SMTP vào đây.

**Nhãn tuổi (436-ФЗ):** cột `age_rating` của bảng `dramas` (0 / 6 / 12 / 16 / 18; mặc định 16, nhập
được bằng CSV). Trang web hiện nhãn trên thẻ phim, trang phim, và ở góc khung hình 5 giây đầu mỗi
tập (lớn hơn 5% diện tích khung). Phim **18+** bị ẩn khỏi trang chủ, Жанры, tìm kiếm và «Моё»
cho tới khi người xem bấm «Мне исполнилось 18 лет» (lưu trong trình duyệt); mở link trực tiếp thì
hỏi xác nhận trước. Nếu đăng phim 18+, ký hiệu tuổi chung của dịch vụ (`AGE_MARK`) phải là 18+
(`docs/legal/ru/age-rating.md`, mục 1.3).

**Phim nhiều phần:** mỗi phần là một phim riêng trong bảng `dramas`, cùng `season_group` (một mã
bất kỳ, ví dụ `posledniy-kod`) và `season_number` = 1, 2, 3… (nhập được bằng CSV, xem
`backend/import-templates/`). Trang web tự hiện nhãn «Сезон N» và nút chuyển phần.

Giá, tên gói và mô tả lấy từ bảng `store_products` (cột `price_rub_kopecks`), sửa trong Studio,
không cần build lại.

## Build để đưa lên mạng

```bash
cd web
cp config.example.json config.prod.json   # điền giá trị thật
npm run build:release                     # = node build.mjs --config config.prod.json --release
```

`--release` dừng build nếu: văn bản pháp lý còn chữ `ЧЕРНОВИК`, `[ЗАПОЛНИТЬ` hoặc `[ПРОВЕРИТЬ ЮРИСТУ`;
thiếu thông tin ИП; API không phải `https://`. Build thường chỉ cảnh báo và hiện dải «Черновик» trên
trang văn bản.

Build tự điền vào văn bản pháp lý: tên app, tên miền, ИНН, ОГРНИП và link tới các văn bản khác.
Các ô `[ЗАПОЛНИТЬ: …]` còn lại do bạn và luật sư điền trực tiếp trong `docs/legal/ru/*.md`.
Trong văn bản Согласие, chữ trên nút là **«Получить код»**, chữ ô tick là
«Я даю согласие на обработку персональных данных».

Đưa lên máy chủ: chép `web/dist` vào thư mục trang web trên VM, xem `deploy/README.md`, mục
"Trang web".

## Bảo mật đã làm

- **Không có bí mật trong trang.** Trang chỉ có khóa công khai. Build từ chối khóa bí mật và quét
  file đầu ra tìm dấu hiệu bí mật (`service_role`, `sb_secret_`, `TKASSA_PASSWORD`, khóa riêng).
- **Tập khóa không lộ link.** Link video chỉ do `get_drama_list` trả về, và hàm này không trả link của
  tập khóa với người chưa có VIP (test kiểm tra điều này). Link CDN có chữ ký và hạn dùng
  (`docs/video-pipeline.md`); trang lấy link mới mỗi lần chuyển tập.
- **Giá và quyền lợi do máy chủ quyết định.** Trang chỉ gửi mã gói; giá, đơn hàng và việc bật VIP do
  `tkassa-init` / `create_payment_order` / `tkassa-notify` (kiểm tra chữ ký của T-Bank) quyết định.
  Trang kết quả thanh toán chỉ **đọc** trạng thái đơn, việc T-Bank chuyển người mua về không bật được gì.
- **Chống XSS.** Mọi dữ liệu từ API và từ đường link chỉ được đưa vào trang dưới dạng chữ
  (`textContent`), không dùng `innerHTML`. Văn bản pháp lý render với HTML tắt. Mỗi trang có
  Content-Security-Policy chỉ cho chạy script của chính trang web (không script nội tuyến, không
  script từ nơi khác), chỉ cho kết nối tới trang web, API và CDN video (`VIDEO_ORIGINS`).
- **Chống chuyển hướng giả.** Sau khi đăng nhập chỉ quay về đường dẫn trong chính trang web
  (`?next=//evil.example` bị bỏ qua). Chỉ chuyển sang trang thanh toán nếu link là `https://` trên
  tên miền `tinkoff.ru` / `tbank.ru`.
- **Phiên đăng nhập.** «Выйти» trên web chỉ đăng xuất trình duyệt này, không đăng xuất app trên
  điện thoại. Mất mạng không bị coi là đăng xuất. Trang không nhận token qua link.
- **Đăng nhập bằng email.** Mã một lần gửi qua thư, không có mật khẩu để lộ; có đồng hồ chờ gửi lại
  mã; máy chủ (Auth) giới hạn số thư và số lần nhập mã.
- **Bản cho app iOS** (`/doc/...`) không có script; build dừng nếu có link ra ngoài `/doc/` trên trang
  web (trang mua, Профиль, trang chủ). Địa chỉ `/doc/...` không tồn tại cũng có trang 404 riêng.
- **Thư viện** cố định phiên bản (`package-lock.json`), cài bằng `npm ci --ignore-scripts`.
- Header bảo mật trên máy chủ (HSTS, chống nhúng trang vào khung, `nosniff`): xem `deploy/Caddyfile`.

## Còn phải làm

- **Nhật ký đồng ý trên máy chủ.** Hiện thời điểm và phiên bản văn bản Согласие được lưu vào
  `user_metadata` của tài khoản (người dùng tự sửa được). Luật sư yêu cầu một bảng nhật ký phía
  máy chủ (user, loại đồng ý, phiên bản, thời điểm, IP): xem `docs/legal/README.md`, mục 2.
- **Chống lạm dụng form đăng nhập.** Ai cũng có thể nhập email bất kỳ để máy chủ gửi thư mã (tạo tài
  khoản rác, gửi thư làm phiền người khác). Auth đã giới hạn theo IP và theo địa chỉ; khi mở bán nên
  bật thêm CAPTCHA.
- **Luật xác thực người dùng.** 149-ФЗ điều 8 khoản 10 (phạt từ 07.07.2026) liệt kê các cách xác thực
  người dùng Nga hợp lệ: số điện thoại Nga, Госуслуги... Email không có trong danh sách. Nhờ luật sư
  xác nhận việc chỉ đăng nhập bằng email (xem `docs/legal/README.md`, mục 5.1).

## Kiểm thử tự động

`npm test` kiểm tra URL thanh toán và luồng trình phát trong DOM cô lập: tiếp tục
đúng giây, không ghi nhầm tiến độ khi đổi tập, bỏ kết quả tải cũ, kết thúc/xem lại,
gợi ý lỗi/trống, chuyển mùa, báo lỗi có kiểm tra tài khoản và chống gửi trùng.
Các bài DOM dùng Linkedom; chúng không thay thế kiểm tra giải mã video trên trình duyệt.

Khi mất mạng, trình phát cho thử lại ngay trong trang, lấy liên kết video mới và giữ
vị trí xem. Tiến độ chưa gửi được được giữ trong bộ nhớ của trang và gửi lại khi
có sự kiện kết nối lại; đổi tài khoản sẽ không ghi tiến độ của người cũ sang người mới.
Đóng hẳn tab trước khi có mạng vẫn có thể mất phần tiến độ chưa đồng bộ.
Thư viện phân biệt lỗi tải dữ liệu với danh sách thực sự trống và có nút thử lại.

Nút xem tiếp thêm `resume=1`; trình phát đọc `get_drama_progress` của tài khoản
hiện tại rồi tua sau khi tải metadata. Chọn tập trực tiếp hoặc xem lại luôn bắt đầu
từ đầu. Gợi ý dùng `get_related_dramas` cùng bộ lọc tuổi với app; báo lỗi dùng
`submit_episode_report` với `platform=web`, không có bình luận công khai.

`tests/e2e.mjs` chạy trình duyệt ảo (Playwright) qua toàn bộ luồng trên Supabase của máy: số mới →
mã đăng nhập từ Mailpit → mua VIP → trang Профиль → đăng nhập lại → xóa tài khoản. Nó cũng kiểm tra CSP,
không có script nội tuyến, không có `innerHTML`, bản `/doc/` không có link mua. Playwright cài
**ngoài** thư mục dự án; cách chạy ghi ở đầu file.

## Hồ sơ, ví xu và thông báo trình duyệt

Bật `ENABLE_COIN_WALLET` và `ENABLE_DAILY_REWARDS` trong cấu hình build để hiện
số dư, 100 giao dịch xu gần nhất và thưởng điểm danh. Cả web và app đọc cùng API;
số dư chỉ đồng bộ khi dùng cùng tài khoản trên cùng backend. Thưởng và ngày nhận
thưởng do server quyết định; website không tự cộng xu. Các cờ này không mở bán xu
hoặc bật thanh toán.

`WEB_PUSH_ENABLED=true` cần `WEB_PUSH_PUBLIC_KEY` và worker phía server (xem
`deploy/dramaru.com.md`). Người dùng tự bật thông báo trong Hồ sơ, cấp quyền rồi
chọn nhắc thưởng/nhắc xem. Mặc định hai loại nhắc đều tắt. Giờ thưởng dùng múi giờ
trình duyệt lúc lưu; nhắc xem sau 24 giờ, không gửi trong khoảng 21:00–10:00.
Đăng xuất tắt đăng ký của trình duyệt này. Đổi tên miền phải bật lại thông báo vì
quyền thuộc từng origin. iPhone cần mở website từ biểu tượng trên màn hình chính.

Kiểm thử `npm test` bao gồm số dư lỗi/khôi phục, nhận thưởng trùng, lịch sử xu,
xác nhận đăng xuất/xóa tài khoản, từ chối quyền, bật–tắt–bật thông báo và đổi tài khoản.
Worker không cache trang hoặc token đăng nhập. Kiểm thử DOM/SQL không thay thế
việc cấp quyền và nhận thông báo thật trên từng trình duyệt/hệ điều hành.
