# Android đồng bộ với iPhone

Tên gói Android (`applicationId`) và namespace: `com.dramaru.app`. Dùng chính xác
tên gói này khi tạo ứng dụng Dramaru trên Google Play Console.

Android và iOS dùng chung mã Flutter, giao diện tiếng Nga và backend. Các thay đổi
ngày 26/10/2026 có trên cả hai nền tảng:

| Phần | Android |
| --- | --- |
| Trang chủ | Ba tab sắp xếp; tag chỉ là lựa chọn trong bộ lọc, đổi tab giữ bộ lọc |
| Bình luận | Đã gỡ giao diện, tài nguyên và luồng gọi API bình luận |
| Thưởng / ví / mua hàng | Ba cấu hình riêng; bản Android đầy đủ bật cả ba |
| Báo lỗi tập phim | Nút cờ, form riêng, tạm dừng video; admin nhận báo lỗi với platform `android` |
| Thông báo | Nhắc quà theo giờ chọn và xem tiếp; hai công tắc riêng, xin quyền Android 13+ |
| Xem tiếp | Dùng lịch sử của cùng tài khoản; player kiểm tra tuổi và quyền xem như iOS |
| Hết phim | Thông báo sau tập cuối, xem lại từ đầu, gợi ý phim cùng tag rồi độ phổ biến; giữ nút mùa tiếp theo nếu có |
| Hướng màn hình | Chỉ dọc trên iPhone và điện thoại Android; mọi phim dùng trình phát vuốt dọc, video ngang giữ đủ khung hình, không có nút mở ngang |
| Quay / chụp màn hình | Cho chụp ảnh; Android 15+ bảo vệ riêng luồng quay/chia sẻ. [Chi tiết và giới hạn](screen-recording.md) |


## Kiểm tra tài khoản và mở tập ngày 03/11/2026

Đã chạy trên máy ảo `dramaru_test`, Android 16 (API 36), bằng email và phim thử
riêng trong Supabase local. Các tình huống đã qua:

- Email mới đăng ký bằng mã; email đã có đăng nhập lại đúng tài khoản.
- Sau xác nhận mã, trang chính vẫn hiện; không bị đóng nhầm thành màn hình đen.
- Đăng xuất giữ tài khoản, số dư và quyền mở tập. «Удалить аккаунт» trong Hồ sơ chỉ gửi yêu cầu xóa
  (xử lý trong 30 ngày, hủy được); không xóa gì ngay.
- Khách không nhận xu, mua VIP hoặc lưu lịch sử/yêu thích; không hiện ví và điểm danh.
- Giá xu nằm trên bảng khóa tập; không có hộp xác nhận trắng thứ hai.
- Chỉ bấm nút mở tập mới trừ xu, đúng một lần; chọn VIP và vào tập khóa không trừ xu.
- Video phát ngay sau khi mở và xem lại không bị tính xu lần nữa.

Lượt kiểm tra phát hiện thêm lỗi: thông báo đổi danh tính đến muộn có thể làm app
bỏ qua kết quả tải ví và hiện 0 xu sau đăng nhập. Đã sửa bằng cách đồng bộ danh tính
trước khi bắt đầu tải ví; có kiểm thử tái hiện lỗi và kiểm thử trên Android.

Chạy lại khi backend, Mailpit, web local cổng 8080 và máy ảo đã mở:

```bash
cd backend
JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home npm run test:android:accounts
```

Runner chỉ chấp nhận máy ảo `dramaru_test`, xóa dữ liệu app thử trên máy ảo và tự dọn
đúng tài khoản, phim, thư OTP thử do nó tạo. Không gửi email ra ngoài và không đưa
khóa quản trị vào APK. Cần cài lại app thường sau kiểm thử.

APK kết nối máy chủ thật: `app/build/server-test/dramaru-android-test.apk`, build 6.
Đã kiểm tra trên máy ảo; lượt này chưa kiểm tra trên điện thoại Android thật.

## Sửa mục gợi ý bị kẹt một phim ngày 03/11/2026

API `get_personal_feed` trả từng nhóm ưu tiên. Một trang ngắn (kể cả chỉ một
phim) chưa có nghĩa là hết danh mục. App tải tiếp với danh sách ID đã nhận để
đủ một trang, giữ thứ tự ưu tiên và bỏ bản trùng; dừng khi máy chủ không trả
phim mới. Nếu một lượt tải sau bị lỗi, các phim đã tải vẫn xem được và có thể
vuốt để thử lại.

Danh sách một phim vẫn nhận vuốt/kéo xuống làm mới. Khi làm mới hoặc đổi gợi ý,
app trở về phim đầu tiên với trạng thái trình phát mới; phản hồi cũ đang chờ
không được ghi đè danh sách mới.

Kiểm thử hồi quy:

```bash
cd app
flutter test test/feed_service_test.dart test/recommendations_test.dart test/feed_progress_policy_test.dart
JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home flutter test integration_test/feed_pagination_test.dart -d emulator-5554
```

Bài tích hợp dùng giao diện thật trên máy ảo Android, giả lập API phân nhóm và
bộ giải mã video để kiểm tra vuốt qua 4 bộ, reset từ trang cuối, kéo làm mới khi
chỉ có 1 bộ, và tải lại sau lỗi mạng. Không cần tài khoản hay thay đổi máy chủ.
Bài này không thay thế kiểm tra bộ giải mã hoặc thao tác trên OnePlus Pad thật.
Đã qua 15 kiểm thử unit/widget liên quan và 3 tình huống tích hợp ở mỗi cấu hình
máy ảo: điện thoại 1080×2400/420 dpi và máy tính bảng 2000×2800/320 dpi.
`dart analyze` cho các file sửa và kiểm thử mới không báo lỗi.

Gói cập nhật đã ký: `app/build/google-play/dramaru-1.0.1-7.aab` (versionCode 7),
đã kiểm tra bằng bundletool và jarsigner, **chưa tải lên Google Play**.
Nhật ký và giới hạn kiểm thử: `app/build/recommendation-fix/verification.json`.

## Cập nhật `1.1.0+11` ngày 04/12/2026 (Push FCM & trang cửa hàng)

- **Remote Push (FCM HTTP v1):** Đã tạo project Firebase `DramaRU` (`dramaru-2efd2`, gói Spark miễn phí),
  đăng ký `com.dramaru.app`, bật FCM API (V1). Đặt `google-services.json` (gitignored) vào
  `app/android/app/google-services.json` để Gradle tự bật nhánh `src/fcm/kotlin` và `DramaRuMessagingService`.
- **Trang cửa hàng Google Play (`ru-RU`, đã xuất bản 04/12/2026):**
  - Tên ứng dụng (`30/30`): `DramaRU: Сериалы, дорамы, кино`
  - Mô tả ngắn (`74/80`): `Короткие дорамы и мини-сериалы по 1–2 минуты: романтика, месть и кино в HD`
  - Bộ ảnh (giữ local tại `store-assets/google-play/`, không commit): Feature Graphic `1024×500` và
    6 ảnh điện thoại khung Android đục lỗ `1080×1920` (`9:16`, PNG không alpha).
- **Gói AAB đã ký:** `app/build/google-play/dramaru-1.1.0-11.aab` (`versionCode = 11`, `versionName = 1.1.0`),
  đã kiểm tra `jarsigner` (`jar verified.`), merged manifest (`DramaRuMessagingService` `android:enabled="true"`),
  và gửi lên kênh **Thử nghiệm khép kín – Alpha**.
- **Trước khi lên Production:** Kiểm tra mục **Data safety** trên Play Console để khai báo token FCM
  (*Device or other IDs → App functionality, không tracking*).

## Chạy bản local

Cần JDK 17, Android SDK và backend local. Máy ảo đã có: `dramaru_test`.

```bash
cd app
export JAVA_HOME="$(brew --prefix openjdk@17)/libexec/openjdk.jdk/Contents/Home"
flutter emulators --launch dramaru_test
flutter run -d emulator-5554 --dart-define-from-file=env/local-android.json
```

APK debug: `app/build/app/outputs/flutter-apk/app-debug.apk` (tính từ gốc repository).
Đây là bản thử kết nối `10.0.2.2` đến backend trên Mac, dành cho máy ảo. Bản dùng trên
điện thoại thật cần địa chỉ backend truy cập được từ điện thoại.

Mẫu cấu hình Android đầy đủ: `app/env/prod-android.example.json`; sao chép thành
`prod-android.json` rồi điền máy chủ thực. Mẫu iOS reader `prod.example.json` có các cờ
thưởng/ví/mua hàng tắt nên không dùng mẫu đó cho bản Android đầy đủ.
Bản release dùng khóa upload riêng qua `app/android/key.properties` (không đưa vào
Git). Xem mẫu `app/android/key.properties.example`; `storeFile` là đường dẫn tuyệt
đối hoặc tương đối với thư mục `app/android`. Khi chuyển máy, cần khôi phục keystore
và mật khẩu tương ứng. Bản debug vẫn dùng khóa debug.

Build AAB để tải lên Google Play Internal testing:

```bash
cd app
flutter build appbundle --release --dart-define-from-file=env/prod-android.json
```

File: `app/build/app/outputs/bundle/release/app-release.aab` (tính từ gốc repository).
Kiểm tra cấu hình máy chủ và các cờ tính năng trong `prod-android.json` trước mỗi
lần build; tăng `versionCode` (`version` sau dấu `+` trong `pubspec.yaml` hoặc
`--build-number`) cho lần tải lên kế tiếp. Sao lưu keystore và `key.properties`
ở nơi riêng tư; chỉ tải file AAB lên Play Console.

## Kiểm tra trên máy ảo

```bash
cd backend
npm run test:android
```

Biến tùy chọn: `ANDROID_TEST_DEVICE=emulator-5554`, `ANDROID_HOME`, `ADB`, `JAVA_HOME`.
Chỉ dùng máy ảo thử nghiệm: Flutter thay app bằng test runner và gỡ sau khi chạy; cần
chạy lại `flutter run` để cài bản thường. Test dùng tài khoản tạm, nhận quà và gửi báo
lỗi thật vào backend local, sau đó xóa tài khoản/báo lỗi này. Khóa service-role chỉ nằm
trong tiến trình Node trên Mac, không đưa vào APK. Quyền thông báo được cấp cho riêng
package thử nghiệm trên máy ảo khi test báo đã sẵn sàng.

Kết quả ngày 26/10/2026: 28 Flutter tests qua; bài kiểm tra Android qua với phát video,
bộ lọc tag, không còn nút bình luận, nhận quà, gửi báo lỗi và kiểm tra hàng đợi admin,
bật/tắt độc lập các lời nhắc, kiểm tra lịch native và thông báo được Android đăng.
Trang đích quà/xem tiếp được kiểm tra qua payload callback của plugin. Cần kiểm tra thêm
thao tác bấm thông báo hệ thống, chế độ tiết kiệm pin và khởi động lại trên Android thật.

Chi tiết lịch, giờ yên lặng và giới hạn đồng bộ: [Thông báo](notifications.md).
