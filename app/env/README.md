# Cấu hình khi build app

- `local.json`: chạy thử với Supabase trên máy (`npm run start` và `npm run functions` trong `backend/`).
  Bản iPhone local bật thưởng/ví, dùng `IOS_READER_MODE=true`, `ENABLE_PURCHASES=false`: không mua trong app.
  Thưởng miễn phí và ví vẫn giữ công tắc riêng. Android local dùng cấu hình riêng bên dưới.
  Backend có thể chạy giả lập (`npm run functions`) hoặc ngân hàng DEMO (`npm run functions:demo`).
- `prod.json` (tự tạo, dựa trên `prod.example.json`): mẫu phát hành iOS reader.
- `prod-android.json` (tự tạo, dựa trên `prod-android.example.json`): Android đầy đủ thưởng,
  ví xu và mua hàng, dùng cùng backend với iPhone reader. Báo lỗi và thông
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
| `IOS_ACCOUNT_LINK_URL` | trống (mặc định) | Chỉ hiện liên kết khi URL khớp `SKExternalLinkAccount` trong Info.plist và StoreKit cho phép. Mở bằng `ExternalLinkAccount`, có thông báo hệ thống, không dùng WebView. Giữ trống đến khi Apple cấp quyền và website HTTPS đã sẵn sàng. [Thiết lập](../../docs/ios-reader-account-link.md). |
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

## Server hiện tại (web và app dùng cùng backend)

Chạy tại gốc repository: `node app/tool/sync-server-config.mjs`. Script lấy URL/API key
công khai từ `web/config.prod.json`, cập nhật các file env được Git bỏ qua và không
đọc secrets của server. `prod.json` giữ các cờ reader hiện có; `server-ios.json` và
`server-android.json` bật ví/thưởng để kiểm tra tương đương bản điện thoại local.
Cả hai dùng website `https://dramaru.com` và API `https://api.dramaru.com`. Mua hàng vẫn tắt khi checkout chưa mở.

```bash
cd app
flutter build apk --debug --dart-define-from-file=env/server-android.json
flutter build ios --simulator --dart-define-from-file=env/server-ios.json
```

Phiên đăng nhập được lưu riêng theo địa chỉ backend. Khi chuyển từ backend local
sang server mới, tài khoản local không được tự nhập sang server; đăng nhập bằng email
trên server để dùng cùng tài khoản với website. Phiên cũ được giữ để có thể quay lại
backend local. Tiến độ chưa gửi lưu trên thiết bị theo backend/tài khoản và gửi lại
khi có mạng hoặc mở lại app. Đăng xuất/đổi tài khoản xóa hàng đợi của người trước.

## Bản để cài thử với dramaru.com

Từ gốc repo chạy `bash app/tool/build-server-test.sh all`, hoặc chọn `android` /
`ios-simulator`. Script chuẩn bị lại cấu hình plugin đúng cho từng kiểu build, dùng
cấu hình công khai của website và không đưa khóa quản trị vào app. Chạy tuần tự hai
kiểu build để các file plugin được sinh đúng theo chế độ debug/release.

- Android: `app/build/server-test/dramaru-android-test.apk` là bản tối ưu để cài thử,
  build mới dùng khóa release trong `android/key.properties`. APK cũ build trước khi
  cấu hình khóa release có thể vẫn ký bằng khóa debug. Bản tải lên Google Play dùng
  AAB; xem [hướng dẫn Android](../../docs/android.md).
- iOS trên Mac: `app/build/server-test/dramaru-ios-simulator.zip`; bản `.app` gốc ở
  `app/build/ios/iphonesimulator/Runner.app`. Chỉ dành cho Simulator, không cài lên iPhone thật.
  Giữ bước ký của Xcode (không dùng `--no-codesign`) để Keychain có quyền lưu phiên
  đăng nhập; bỏ bước ký có thể gây lỗi `-34018` và màn hình trắng lúc khởi động.
- Cả hai dùng `https://api.dramaru.com` và `https://dramaru.com`, bật ví xu/điểm danh,
  tắt mua hàng. Bản test iOS tắt reader mode để mở tập bằng xu ngay trong app,
  giống Android. `prod.json` vẫn giữ cấu hình reader dành cho bản phát hành.
- Đăng nhập bằng cùng email trên web để dùng cùng tài khoản. Tài khoản của backend
  local trên Mac không tự chuyển sang server.

Các lượt nên thử: mở danh mục/phim, đăng nhập, xem tiếp sau khi đóng app, đổi tài
khoản, ngắt/kết nối mạng, nhận thưởng và đồng bộ tập đã mở từ website. Chứng chỉ ký
cho iPhone thật và bản phát hành trên kho được chuẩn bị riêng khi cần.
