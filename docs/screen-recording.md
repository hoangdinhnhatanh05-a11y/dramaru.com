# Cho chụp ảnh, bảo vệ nội dung khi quay màn hình

Yêu cầu: chụp ảnh màn hình bình thường vẫn được; khi quay/chia sẻ màn hình, không để lộ
nội dung phim. Bảo vệ bật trong cả debug và release, không có công tắc tắt trong app.

| Nền tảng | Quay/chia sẻ màn hình | Chụp ảnh bình thường |
| --- | --- | --- |
| Android 15+ | Đánh dấu nội dung nhạy cảm cho MediaProjection; theo dõi quay để che UI và dừng phát | Cho phép khi không có phiên quay/chia sẻ đang hoạt động |
| Android 14 trở xuống | Chưa có API công khai tách riêng hai việc này; giữ khả năng chụp ảnh, không cam kết chặn hình ảnh trong bản quay | Cho phép |
| iOS 15+ | Che nội dung bằng cửa sổ native và dừng player khi hệ thống báo quay/phản chiếu/AirPlay | Cho phép; không dùng thủ thuật secure text field hay API riêng |

Android không đặt `FLAG_SECURE` thường trực, vì cờ đó cấm cả chụp ảnh. Android 15+ dùng
`View.CONTENT_SENSITIVITY_SENSITIVE` trên cửa sổ app và
`WindowManager.addScreenRecordingCallback` với quyền `DETECT_SCREEN_RECORDING`.
Âm thanh nội bộ bị loại khỏi playback capture bằng `allowAudioPlaybackCapture=false`
và `AudioManager.ALLOW_CAPTURE_BY_NONE` trước khi khởi tạo player.

iOS theo dõi `sceneCaptureState` từ iOS 17, kết hợp `UIScreen.isCaptured` và thông báo
thay đổi trạng thái để hỗ trợ iOS 15–16. Lớp che native cập nhật không có animation,
không chờ Flutter vẽ lại. Khi app ra nền, lớp che cũng giữ nội dung khỏi ảnh app switcher.
Trạng thái được gửi sang Dart để dừng cả hình và tiếng của mọi player đang tồn tại.
Các lệnh play, khởi tạo chậm và play đang chờ platform đều kiểm tra lại trạng thái.
Ảnh chụp khi lớp che đang hiện sẽ chụp chính lớp che đó.

Đây là bảo vệ theo API hệ điều hành, không phải DRM. iOS không cung cấp API để khóa nút
quay của hệ thống; phản ứng bắt đầu khi hệ thống gửi trạng thái capture, nên không hứa
không lọt bất kỳ khung hình nào. Quay cửa sổ giả lập từ macOS/công cụ developer, thiết bị
đã can thiệp hệ thống hoặc quay bằng camera khác nằm ngoài phạm vi bảo vệ này.

## Kiểm tra

- `flutter test test`: kiểm tra khóa phát trước trạng thái đầu tiên, event mới hơn snapshot,
  trạng thái không hỗ trợ, lỗi native, nhiều player, init/play đang chờ và che toàn Navigator.
- `xcodebuild test ... -only-testing:RunnerTests`: kiểm tra cửa sổ che với capture có sẵn,
  capture bật/tắt khi app đang mở và app switcher. Test dùng trait UIKit công khai, không
  thêm đường tắt tắt bảo vệ vào app phát hành.
- `npm run test:android` trong `backend/`: kiểm tra playback, thưởng, báo lỗi và thông báo
  vẫn hoạt động trên Android sau khi bật bảo vệ. Sau test cài lại app thường.
- Trên Android đang không quay, window flags không có `SECURE`; quyền phát hiện quay
  được cấp cho package. Cần thử thêm recorder hệ thống/MediaProjection và screenshot
  bằng phím cứng trên điện thoại thật trước khi phát hành.

Tham khảo API chính thức:

- [Android content sensitivity](https://developer.android.com/reference/android/view/View#CONTENT_SENSITIVITY_SENSITIVE)
- [Android phát hiện quay màn hình](https://developer.android.com/about/versions/15/features#screen-recording-detection)
- [Android chính sách thu âm nội bộ](https://developer.android.com/media/platform/av-capture)
- [Apple scene capture state](https://developer.apple.com/documentation/uikit/uitraitcollection/scenecapturestate)
- [Apple phản ứng với screen capture](https://developer.apple.com/library/archive/qa/qa1970/)

Kết quả local 26/10/2026: 36 Flutter tests và 3 XCTest native đều qua; bài Android parity
qua sau thay đổi. Đã build và cài lại app thường trên iPhone 18 Pro simulator (iOS 27)
và máy ảo Android 16. Analyzer không có lỗi mới. Thử capture UIKit dùng trait mô phỏng;
chưa xác nhận recorder phần cứng trên điện thoại thật.
