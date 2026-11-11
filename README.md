# DramaRU

Server mới `45.81.33.78`, mã nguồn `/opt/stacks/dramaru.com`:
[cấu hình, xem thử qua SSH, DNS/HTTPS và sao lưu](deploy/dramaru.com.md).

Dịch vụ xem phim ngắn dọc (kiểu DramaBox / ReelShort) cho người xem ở **Nga**: app iOS, app Android và
trang web, giao diện tiếng Nga. Mọi máy chủ và dữ liệu nằm ở Nga (Yandex Cloud), đúng luật 152-ФЗ.

| Thư mục | Là gì |
|---|---|
| `app/` | App Flutter (iOS + Android). Dựa trên VideoOne của BytePlus (Apache-2.0), đã thay trình phát và backend |
| `backend/` | Supabase: database, quy tắc ВИП/xu, thanh toán T-Kassa, nhật ký đồng ý, công cụ nhập phim và video |
| `web/` | Trang web tiếng Nga: xem phim, mua ВИП bằng T-Kassa, văn bản pháp lý. Xem `web/README.md` |
| `deploy/` | Dựng backend tự host trên máy ảo Yandex Cloud. Xem `deploy/README.md` |
| `docs/` | Hướng dẫn: video, thanh toán, nộp App Store, pháp lý (`docs/legal/`) |
| `screenshots/ru/`, `screenshots/ru-6.9/` | Ảnh màn hình app iOS tiếng Nga (`ru-6.9`: đúng cỡ App Store 6.9 inch) |

## Cách dịch vụ hoạt động

```
Người xem ở Nga
  ├─ App iOS ("reader": không bán gì) ─┐
  ├─ App Android (xu + ВИП, T-Kassa) ──┼──► api.<tên miền>: Supabase tự host trên VM Yandex
  └─ Trang web (mua ВИП, T-Kassa) ─────┘       ├─ Postgres: phim, tài khoản, ВИП, xu, đồng ý
                                               ├─ Auth: tài khoản khách + đăng nhập bằng mã email
                                               └─ Edge Functions: tkassa-init / tkassa-notify
  Video ◄── video.<tên miền>: Yandex Cloud CDN ◄── Object Storage (bucket đóng, link có chữ ký, hết hạn sau 6 giờ)
```

- **Thanh toán**: App Store và Google Play không nhận thanh toán ở Nga, nên tiền đi qua **T-Kassa**
  (T-Bank, ИП của bạn). Server tự tính giá và cộng ВИП/xu khi T-Bank báo đã trả; app không tự cộng được.
- **iOS là app "reader"** (App Store Guideline 3.1.3(a)): không có xu, giá, cửa hàng, nút hay link mua.
  Tập bị khóa chỉ hiện «Эта серия доступна с ВИП‑доступом». Người xem mua ВИП trên trang web rồi
  đăng nhập vào app bằng cùng email. Mẫu phát hành giữ chế độ này; thưởng hằng ngày và ví xu
  nay có công tắc riêng (`ENABLE_DAILY_REWARDS`, `ENABLE_COIN_WALLET`, `ENABLE_PURCHASES`).
- **Android** có cùng các thay đổi giao diện, thưởng, báo lỗi và thông báo với iPhone;
  đã build và kiểm tra tích hợp trên máy ảo. [Cấu hình, APK và cách kiểm tra](docs/android.md).

## Tính năng

- **Thông báo:** nhắc nhận quà theo giờ tự chọn và xem tiếp phim đang dở; bật/tắt riêng trong Hồ sơ. [Cách hoạt động và kiểm tra](docs/notifications.md).
- **iOS reader:** quản lý tài khoản qua liên kết StoreKit sau khi Apple cấp quyền;
  tự cập nhật VIP khi quay lại app, có nút cập nhật quyền xem trên tập khóa.
  [Cấu hình và điều kiện bật liên kết](docs/ios-reader-account-link.md).

- **Trang chủ** kiểu ReelShort: logo + ô tìm kiếm trên một hàng; tab «Популярное · Новинки · Топ», chọn thể loại trong bộ lọc;
  lưới 3 cột ảnh bìa (nhãn «ТОП‑N» / «Новинка» / «Сезон N», nhãn tuổi, lượt xem); thẻ nổi **«Продолжить»**
  để xem tiếp phim đang dở.
- **«Рекомендации»**: lướt dọc tập 1 của các phim, tự phát (phim 18+ không có ở đây).
- **Trình phát chỉ dọc**: vuốt chuyển tập, tự sang tập sau, tốc độ phát, «Мой список»,
  nhớ tập và giây đang xem.
- **Phim nhiều phần**: nhãn «Сезон 2» trên bìa, nút chọn phần trong trình phát, «Следующий сезон» khi xem hết.
- **Hết phim**: sau tập cuối hiện «Вы посмотрели все серии!», nút xem lại từ đầu và tối đa 6 phim khác;
  ưu tiên tag chung rồi lượt xem, loại bộ vừa xem/các mùa cùng bộ, phim ẩn và phim chưa có tập.
  Gợi ý 18+ tuân theo lựa chọn hiển thị của người xem. Nếu không có phim khác, hiện thông báo trống;
  lỗi tải gợi ý có nút thử lại. Bộ có mùa tiếp theo vẫn dùng nút «Следующий сезон».
- **Nhãn tuổi** (436-ФЗ): «0+ / 6+ / 12+ / 16+ / 18+» trên bìa phim và ở góc video trong 5 giây đầu mỗi tập.
  Phim 18+ hỏi «Мне исполнилось 18 лет» một lần trên mỗi máy trước khi phát (Android, web).
  **iPhone không có phim 18+** (App Store 16+): không công tắc, không trong danh sách, không phát được.
- **Báo lỗi tập phim**: nút cờ trong trình phát/đề xuất, chọn loại lỗi và thêm mô tả; tự gắn phim,
  số tập và vị trí xem. Chỉ admin xem và xử lý, không hiển thị công khai.
- **Tài khoản**: khách chỉ xem các tập miễn phí. Một luồng **email + mã 6 số** dùng chung cho đăng nhập
  và đăng ký; email mới được xác nhận rồi mới có ví xu, thưởng, VIP, yêu thích và lịch sử xem.
  Đăng xuất giữ nguyên tài khoản. **Xóa tài khoản** (Apple 5.1.1(v), Google Play): Hồ sơ → «Удалить аккаунт»
  gửi yêu cầu, người vận hành xóa trong 30 ngày và giữ hồ sơ thanh toán; trước đó người dùng hủy được
  (xem `docs/legal/privacy-operations.md`). API xóa ngay `delete_my_account()` vẫn bị tắt.
- **Đồng ý theo 152-ФЗ**: màn hình đầu tiên có ô đồng ý bắt buộc, ô nhận tin (tùy chọn), link Соглашение,
  Политика, Согласие và dòng xác nhận đủ 16 tuổi. Mọi lần đồng ý / rút lại được ghi vào bảng `consents`
  (phiên bản văn bản, thời điểm, IP). Văn bản đổi phiên bản thì app hỏi lại. Trong hồ sơ: bật/tắt nhận tin; yêu cầu về dữ liệu qua bộ phận hỗ trợ.
- **Tìm kiếm** theo tên. Chữ trong app theo luật tiếng Nga 168-ФЗ: «ВИП», «почта» thay cho chữ Latin.

## Chạy thử trên máy Mac

Cần: Docker Desktop, Node.js, Flutter, Xcode (đã cài trên ổ MSI).

```bash
cd backend
npm install
npm run setup:local    # một lần: tạo supabase/functions/.env.local cho chế độ thử
npm run start          # Supabase trên máy: database, đăng nhập, trang quản trị
npm run functions      # hàm thanh toán ở chế độ thử (để chạy ở một tab Terminal riêng)
```

```bash
cd web
npm ci --ignore-scripts
npm run build
npm run serve          # trang web ở http://127.0.0.1:8080 (app đọc văn bản pháp lý ở đây)
```

```bash
cd app
export DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer
flutter run --dart-define-from-file=env/local.json --dart-define=IOS_READER_MODE=true
```

- Trang quản trị (Supabase Studio): http://127.0.0.1:54323
- Hộp thư ảo nhận mã đăng nhập: http://127.0.0.1:54324
- Ở chế độ thử, đơn T-Kassa được xác nhận ngay, không mở trang thanh toán thật.
- Bỏ `IOS_READER_MODE=true` để thấy bản có xu và cửa hàng (giống Android).

> Xcode nằm trên ổ MSI nên mỗi lệnh `flutter` cần `DEVELOPER_DIR` như trên. Muốn bỏ bước này, chạy một lần
> (cần mật khẩu máy): `sudo xcode-select -s /Volumes/MSI/Applications/Xcode.app/Contents/Developer`

**Kiểm thử tự động** (app tự bấm qua các màn hình trên máy ảo iPhone; cần khóa quản trị của Supabase local):

```bash
cd app
KEY=$(cd ../backend && npx supabase status -o env | sed -n 's/^SERVICE_ROLE_KEY="\(.*\)"$/\1/p')
flutter test integration_test -d "iPhone 18 Pro" --dart-define-from-file=env/local.json \
  --dart-define=TEST_SERVICE_ROLE_KEY="$KEY"
```

Gồm: `app_test`, `store_account_test`, `reader_mode_test`, `consent_test`, `seasons_test`, `age_rating_test`.

## Đăng phim

Quy trình đầy đủ (chuẩn bị video bằng ffmpeg, tải lên Yandex, nhập CSV): **`docs/video-pipeline.md`**.
Tóm tắt:

```bash
cd backend
npm run videos:prepare -- ~/Phim/nguon ~/Phim/da-xu-ly   # chuyển sang MP4 720×1280
npm run videos:upload -- ~/Phim/da-xu-ly                  # tải lên bucket dramaru-video
SUPABASE_URL=... SUPABASE_SERVICE_ROLE_KEY=... npm run import -- --dramas phim.csv --episodes tap.csv
```

Mẫu CSV ở `backend/import-templates/`. Các cột của phim: `title`, `description`, `cover_url`, `orientation`
(dọc/ngang), `free_episodes`, `episode_price`, `tags` (cách nhau bằng `|`), `banner`, `sort_order`,
`released_at` (ngày ra mắt), `season_group` + `season_number` (phim nhiều phần), `age_rating`
(0, 6, 12, 16, 18; để trống = 16). Tập: `drama_title`, `episode_number`, `video_path` (đường dẫn trong bucket),
`cover_url`, `duration_seconds`. Chạy lại không bị trùng.

Khóa `service_role` có toàn quyền database: chỉ dùng trên máy bạn, không đưa vào app hay trang web.

**Con số kinh doanh** sửa trong bảng `app_settings` (không cần cập nhật app). Gói ВИП/xu và giá bằng rúp
nằm trong bảng `store_products`.

## Đưa lên máy chủ và phát hành

| Việc | Hướng dẫn |
|---|---|
| Dựng backend trên Yandex Cloud (VM, HTTPS, sao lưu) | `deploy/README.md` |
| Kho video + CDN có chữ ký | `docs/video-pipeline.md` |
| Kết nối T-Kassa thật | `docs/payments-tkassa.md` |
| Trang web | `web/README.md` |
| Cấu hình build app (`prod.json`) | `app/env/README.md` |
| Tài khoản demo cho người duyệt Apple | `docs/app-store-review.md` |
| **Nộp App Store / TestFlight** | **`docs/app-store-submission.md`** |
| Văn bản pháp lý, việc cần luật sư xem | `docs/legal/README.md` |
| **Checklist bảo mật trước khi lên production** | **`docs/pre-launch-security.md`** |
| Ép cập nhật, nhắc cập nhật, bảo trì (không cần build lại app) | `docs/app-config.md` |

## Chưa làm

- Nộp bản Android đã kiểm thử lên RuStore / Google Play theo cấu hình cửa hàng.
- Nút «Управление аккаунтом» dẫn ra trang web trong app iOS: cần Apple cấp External Link Account
  Entitlement trước (xem `app/env/README.md`).
- Kiểm tra icon trước lần tải lên App Store đầu tiên; Bundle ID iOS đã là `com.dramaru.app`, thống nhất với Android.
- Luật sư xem lại văn bản pháp lý và việc đăng nhập bằng email theo 149-ФЗ (`docs/legal/`).
- Thông báo đẩy khi có tập mới, thống kê lượt xem và doanh thu.
