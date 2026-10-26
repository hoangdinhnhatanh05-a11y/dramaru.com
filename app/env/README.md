# Cấu hình khi build app

- `local.json`: chạy thử với Supabase trên máy (`npm run start` và `npm run functions` trong `backend/`).
  Mua bằng T-Kassa ở chế độ thử: backend chạy với `TKASSA_DEV_AUTOCONFIRM=true` nên đơn được xác nhận
  ngay, không mở trang thanh toán, không trừ tiền thật. `IOS_READER_MODE=false` để thử mua trên máy ảo iOS.
- `prod.json` (tự tạo, dựa trên `prod.example.json`): bản phát hành.

| Biến | Giá trị | Ý nghĩa |
| --- | --- | --- |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | | API của backend (máy chủ tự host: `https://api.<tên miền>`) |
| `PAYMENT_PROVIDER` | `tkassa` (mặc định) | Bán xu / VIP bằng rúp qua T-Bank (Edge Function `tkassa-init`), mở trang thanh toán trong app |
| | `iap` | App Store / Google Play In-App Purchase (cách cũ, giữ lại cho thị trường khác) |
| | `dev` | Chỉ để thử trên máy: gửi thẳng tới `iap-verify` (backend cần `IAP_ALLOW_UNVERIFIED=true`). **Không** dùng cho bản phát hành |
| `IOS_READER_MODE` | `true` (mặc định) | Bản iOS kiểu "reader": không có xu, điểm danh, cửa hàng, giá hay nút mua. Tập bị khóa chỉ hiện «Эта серия доступна с ВИП‑доступом»; VIP mua trên trang web và dùng chung email đăng nhập. Không ảnh hưởng Android |
| `IOS_ACCOUNT_LINK_URL` | trống (mặc định) | **Để trống trong bản gửi App Store.** Nếu có: thêm mục «Управление аккаунтом» ở tab Tôi (bản iOS reader), mở thẳng trang này. Apple chỉ cho app reader dẫn ra trang tài khoản bên ngoài khi có External Link Account Entitlement, và khi đó còn phải có entitlement `com.apple.developer.storekit.external-link.account`, khóa `SKExternalLinkAccount` trong `Info.plist` và mở link qua API `ExternalLinkAccount` của StoreKit (hiện bảng thông báo của hệ thống). `ios/Runner` chưa có những thứ này, nên đặt biến này trong bản phát hành sẽ bị từ chối (mục 3.1.1 / 3.1.3) |
| `SITE_URL` | `https://dramaru.example` (mặc định) | Trang web của dịch vụ (máy chủ ở Nga). App mở văn bản pháp lý ở `${SITE_URL}/doc/consent/`, `/doc/privacy/`, `/doc/terms/`, `/doc/support/` và đọc phiên bản văn bản từ `${SITE_URL}/legal-versions.json` khi ghi nhận sự đồng ý (152-ФЗ). Local: `http://127.0.0.1:8080` (`web/serve.mjs`) |
| `TERMS_URL`, `PRIVACY_URL` | trống (mặc định) | Chỉ khi muốn thay trang lấy từ `SITE_URL` (`/doc/terms/`, `/doc/privacy/`) |
| `SUPPORT_EMAIL` | trống (mặc định) | Nếu có: «Написать в поддержку» mở thư tới địa chỉ này; nếu không: trang `${SITE_URL}/doc/support/` |

```
flutter run --dart-define-from-file=env/local.json
flutter build ipa --dart-define-from-file=env/prod.json
flutter build appbundle --dart-define-from-file=env/prod.json
```

Code của app không gọi máy chủ nước ngoài nào (152-ФЗ điều 12): mọi link đều lấy từ `SITE_URL` và `SUPABASE_URL`. Ảnh bìa và video theo link trong cơ sở dữ liệu: dữ liệu mẫu `[Пример]` ở máy local còn dùng link thử nghiệm nước ngoài, bản phát hành phải dùng CDN ở Nga.
In-App Purchase / StoreKit chỉ được khởi tạo khi `PAYMENT_PROVIDER=iap` (iOS: plugin chỉ đăng ký khi Dart gọi tới, xem `ios/Runner/AppDelegate.swift`).

Máy ảo Android không gọi được `127.0.0.1` của máy Mac, nên dùng file riêng:

```
flutter run -d emulator-5554 --dart-define-from-file=env/local-android.json
```

Thử bản iOS reader trên máy ảo (ghi đè giá trị trong file):

```
flutter run --dart-define-from-file=env/local.json --dart-define=IOS_READER_MODE=true
```
