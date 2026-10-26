# Android đồng bộ với iPhone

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
Trước phát hành cần cấu hình keystore riêng; cấu hình Gradle hiện tại dùng khóa debug.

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
