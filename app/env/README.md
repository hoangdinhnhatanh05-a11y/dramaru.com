# Cấu hình khi build app

- `local.json`: chạy thử với Supabase trên máy (`npm run start` và `npm run functions` trong `backend/`).
  Ba cờ thưởng, ví và mua hàng đều bật trong cấu hình local.
  Mua bằng T-Kassa ở chế độ thử: backend chạy với `TKASSA_DEV_AUTOCONFIRM=true` nên đơn được xác nhận
  ngay, không mở trang thanh toán, không trừ tiền thật. `IOS_READER_MODE=false` để thử mua trên máy ảo iOS.
- `prod.json` (tự tạo, dựa trên `prod.example.json`): mẫu phát hành iOS reader.
- `prod-android.json` (tự tạo, dựa trên `prod-android.example.json`): Android đầy đủ thưởng,
  ví xu và mua hàng, giống các tính năng đang bật trên bản iPhone local. Báo lỗi và thông
  báo dùng chung mã với iOS. File chứa cấu hình thực tế này không đưa vào Git.

| Biến | Giá trị | Ý nghĩa |
| --- | --- | --- |
| `SUPABASE_URL`, `SUPABASE_ANON_KEY` | | API của backend (máy chủ tự host: `https://api.<tên miền>`) |
| `PAYMENT_PROVIDER` | `tkassa` (mặc định) | Bán xu / VIP bằng rúp qua T-Bank (Edge Function `tkassa-init`), mở trang thanh toán trong app |
| | `iap` | App Store / Google Play In-App Purchase (cách cũ, giữ lại cho thị trường khác) |
| | `dev` | Chỉ để thử trên máy: gửi thẳng tới `iap-verify` (backend cần `IAP_ALLOW_UNVERIFIED=true`). **Không** dùng cho bản phát hành |
| `IOS_READER_MODE` | `true` (mặc định) | Bản iOS reader không mua trong app và không mở tập bằng xu; tập khóa chỉ hiện thông báo ВИП. Điểm danh và ví xu dùng các công tắc riêng bên dưới. Không ảnh hưởng Android |
| `ENABLE_DAILY_REWARDS` | `true` nếu không đặt | Hiện thẻ điểm danh, popup thưởng và cho nhận thưởng, độc lập với chế độ reader và mua hàng |
| `ENABLE_COIN_WALLET` | `true` nếu không đặt | Hiện số dư xu và lịch sử xu; khi tắt mua hàng, bấm ví mở lịch sử thay vì cửa hàng |
| `ENABLE_PURCHASES` | `true` nếu không đặt | Cho mở cửa hàng, nạp xu/mua VIP và khởi tạo thanh toán. iOS reader luôn chặn mua hàng dù cờ này bật |
| `IOS_ACCOUNT_LINK_URL` | trống (mặc định) | **Để trống trong bản gửi App Store.** Nếu có: thêm mục «Управление аккаунтом» ở tab Tôi (bản iOS reader), mở thẳng trang này. Apple chỉ cho app reader dẫn ra trang tài khoản bên ngoài khi có External Link Account Entitlement, và khi đó còn phải có entitlement `com.apple.developer.storekit.external-link.account`, khóa `SKExternalLinkAccount` trong `Info.plist` và mở link qua API `ExternalLinkAccount` của StoreKit (hiện bảng thông báo của hệ thống). `ios/Runner` chưa có những thứ này, nên đặt biến này trong bản phát hành sẽ bị từ chối (mục 3.1.1 / 3.1.3) |
| `SITE_URL` | `https://dramaru.example` (mặc định) | Trang web của dịch vụ (máy chủ ở Nga). App mở văn bản pháp lý ở `${SITE_URL}/doc/consent/`, `/doc/privacy/`, `/doc/terms/`, `/doc/support/` và đọc phiên bản văn bản từ `${SITE_URL}/legal-versions.json` khi ghi nhận sự đồng ý (152-ФЗ). Local: `http://127.0.0.1:8080` (`web/serve.mjs`) |
| `TERMS_URL`, `PRIVACY_URL` | trống (mặc định) | Chỉ khi muốn thay trang lấy từ `SITE_URL` (`/doc/terms/`, `/doc/privacy/`) |
| `SUPPORT_EMAIL` | trống (mặc định) | Nếu có: «Написать в поддержку» mở thư tới địa chỉ này; nếu không: trang `${SITE_URL}/doc/support/` |

```
flutter run --dart-define-from-file=env/local.json
flutter build ipa --dart-define-from-file=env/prod.json
flutter build appbundle --dart-define-from-file=env/prod-android.json
```

Code của app không gọi máy chủ nước ngoài nào (152-ФЗ điều 12): mọi link đều lấy từ `SITE_URL` và `SUPABASE_URL`. Ảnh bìa và video theo link trong cơ sở dữ liệu: dữ liệu mẫu `[Пример]` ở máy local còn dùng link thử nghiệm nước ngoài, bản phát hành phải dùng CDN ở Nga.
In-App Purchase / StoreKit chỉ được khởi tạo khi `PAYMENT_PROVIDER=iap` (iOS: plugin chỉ đăng ký khi Dart gọi tới, xem `ios/Runner/AppDelegate.swift`).

Máy ảo Android không gọi được `127.0.0.1` của máy Mac, nên dùng file riêng:

```
flutter run -d emulator-5554 --dart-define-from-file=env/local-android.json
```

APK để thử trên máy ảo Android:

```bash
flutter build apk --debug --dart-define-from-file=env/local-android.json
```

File ở `build/app/outputs/flutter-apk/app-debug.apk`. Địa chỉ `10.0.2.2` dành cho máy
ảo Android truy cập backend trên Mac; bản cài trên điện thoại thật cần cấu hình máy
chủ truy cập được từ điện thoại. Bản phát hành còn cần keystore ký riêng.

Kiểm tra các thay đổi chung với iPhone trên Android: mở `dramaru_test`, đặt `JAVA_HOME`
tới JDK 17, rồi chạy `npm run test:android` trong `backend/`. Bộ kiểm tra dùng tài khoản
tạm và tự dọn; sau kiểm tra, chạy lại lệnh `flutter run` ở trên để cài bản app thường.

Thử bản iOS reader trên máy ảo (ghi đè giá trị trong file):

```
flutter run --dart-define-from-file=env/local.json --dart-define=IOS_READER_MODE=true
```

## Điện thoại thật dùng backend trên Mac

Điện thoại và Mac vào cùng mạng. Tạo `local-device.json` từ `local.json`, thay
`SUPABASE_URL` bằng `http://<MAC_IP>:54321` và `SITE_URL` bằng
`http://<MAC_IP>:8081`. File này được bỏ qua trong Git. Giữ backend chạy trên Mac;
địa chỉ `127.0.0.1` và `10.0.2.2` của các bản máy ảo không dùng cho kết nối này.

Chạy thêm web cho điện thoại, giữ web admin hiện tại ở localhost:

```bash
HOST=<MAC_IP> node web/serve.mjs 8081
cd app
flutter run -d <DEVICE_ID> --dart-define-from-file=env/local-device.json
```

iPhone cần Developer Mode và Personal Team/Development Team trong Xcode để ký app.
Cho phép kết nối mạng cục bộ khi iOS hỏi. Nếu địa chỉ Mac thay đổi, cập nhật file cấu
hình rồi build lại. Đây là cấu hình thử tại chỗ; dùng máy chủ online cho bản phát hành.

## Thử nhận thưởng mà không mua hàng

```bash
flutter run --dart-define-from-file=env/local.json \
  --dart-define=IOS_READER_MODE=false --dart-define=ENABLE_PURCHASES=false
```

Điểm danh, số dư, lịch sử và mở tập bằng xu sẵn có vẫn hoạt động. App không hiện nút nạp,
không mở cửa hàng và không gọi luồng thanh toán; thiếu xu thì hướng dẫn nhận thưởng hằng ngày.
`ENABLE_COIN_WALLET=false` chỉ ẩn ví/lịch sử, không tự tắt điểm danh.

Nếu dùng `IOS_READER_MODE=true`, có thể bật thưởng/ví riêng, nhưng tập bị khóa vẫn dùng quyền VIP
như mô hình reader trước đây. Mẫu `prod.example.json` giữ cấu hình reader nghiêm ngặt với ba cờ
đều `false`; khi chuẩn bị phát hành cần chọn rõ cấu hình mong muốn.
