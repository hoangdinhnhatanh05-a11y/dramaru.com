# Thông báo nhắc quay lại app

Trong app: **Профиль → Уведомления**; thẻ điểm danh cũng có nút **Напоминать о подарках**.
Hai loại đều tắt mặc định. Bật công tắc mới hỏi quyền iOS/Android. Người dùng có thể chọn từng
loại, đổi giờ nhận quà, mở cài đặt hệ thống hoặc gửi thông báo thử sau 10 giây.

- **Quà hằng ngày:** mặc định 20:00 theo múi giờ điện thoại. Hẹn tối đa 14 ngày phía trước,
  bổ sung mỗi lần mở app. Nhận quà trên app hủy lời nhắc trước lần mở quà tiếp theo;
  `get_checkin_status.next_claim_at` lấy mốc từ múi giờ cấu hình trên server.
- **Xem tiếp:** một lời nhắc sau 24 giờ kể từ tiến độ xem gần nhất trên thiết bị.
  Khung yên lặng 21:00–10:00; cách lời nhắc quà ít nhất hai giờ. Tiếp tục xem thay thế lời
  nhắc cũ; phát hiện xem hết tập cuối thì hủy. Lịch sử quá cũ không tự tạo thông báo mỗi ngày.
  Thông báo không đưa tên phim lên màn hình khóa.
- Bấm quà mở thẻ điểm danh; bấm xem tiếp tải thông tin phim hiện còn xuất bản rồi mở player
  với tiến độ tài khoản, dùng tiến độ thiết bị nếu server chưa có. Kiểm tra tuổi/quyền xem
  vẫn qua player hiện tại. Phim bị gỡ có thông báo lỗi, không mở URL video cũ.
- Tắt quyền hệ thống hoặc công tắc sẽ hủy lịch tương ứng khi app cập nhật trạng thái.
  Đổi tài khoản, đăng xuất, xóa tài khoản hoặc rút đồng ý dữ liệu sẽ xóa lịch và lựa chọn
  của tài khoản cũ trên máy. Payload được đối chiếu với tài khoản hiện tại.
- `ENABLE_DAILY_REWARDS=false` ẩn công tắc quà và xóa lịch quà; xem tiếp độc lập với
  mua hàng, ví xu và iOS reader mode. Không thay đổi lựa chọn nhận quảng cáo qua email.

## Cài đặt và giới hạn

Áp dụng migration `20261026000300_notification_reminders.sql` trước khi phát hành app.
Dependencies: `flutter_local_notifications`, `flutter_timezone`, `timezone`.
iOS dùng UserNotifications delegate, không cần APNs key hay Background Modes.
Android có quyền thông báo, receiver hẹn giờ/khởi động lại, desugaring và icon riêng.
Android dùng lịch không chính xác tuyệt đối, không xin quyền exact alarm; hệ điều hành có
thể trì hoãn khi tiết kiệm pin. iOS Focus/tóm tắt thông báo cũng có thể đổi giờ hiển thị.

Đây là **thông báo hẹn trên thiết bị**, chưa phải chiến dịch push từ admin. Không gửi token
thiết bị tới dịch vụ bên ngoài và không thêm Firebase. Khi app đóng, lịch đã hẹn vẫn do
hệ điều hành xử lý. Sau 14 ngày không mở app, lời nhắc quà hết lịch. Nhận quà/xem phim trên
thiết bị khác chỉ đồng bộ khi mở app này, vì vậy lời nhắc quà dùng câu điều kiện.
Giờ máy cần chính xác; đổi múi giờ được áp dụng lại khi mở app.

## Kiểm tra

```bash
cd app
flutter test test
dart analyze lib test integration_test
cd ../backend
npm run test:notifications
```

Backend test chỉ chạy localhost, tạo tài khoản/phim tạm và tự dọn. Kiểm tra mốc quà,
quyền truy cập và phim bị ẩn/xóa. Flutter test kiểm tra quyền bị từ chối, tắt công tắc khi
quyền đã bị thu hồi, đổi tài khoản giữa lúc đặt lịch, lưu tùy chọn, DST, giờ yên lặng,
không lặp lời nhắc xem cũ, payload khởi động và màn hình tùy chọn.

Trên thiết bị: bật một công tắc và cho phép thông báo → **Проверить уведомления** → về
màn hình Home của điện thoại → đợi khoảng 10 giây → bấm thông báo để về màn hình tùy chọn.
Thử thêm khi app đã đóng, từ chối quyền và mở lại quyền trong Settings. Trước phát hành
cần thử trên iPhone/Android thật với bản release và Focus/tiết kiệm pin.

Kết quả kiểm tra local ngày 26/10/2026: 28 Flutter tests qua, API test qua và dọn sạch fixture;
build iOS simulator và APK debug thành công. Trên iPhone 18 Pro giả lập đã nhận thông báo
ở nền, mở lại màn hình tùy chọn, mở thẻ quà sau khi đóng app, và mở player từ lời nhắc
xem tiếp. Phần mã thông báo không có lỗi/cảnh báo analyzer mới; toàn dự án còn cảnh báo
và API deprecated có sẵn. Kiểm tra tiếp trên máy ảo Android đã qua: đăng thông báo native,
bật/tắt và hủy lịch, các trang đích quà/xem tiếp. Xem [kiểm tra Android](android.md).
Chưa kiểm tra thông báo trên thiết bị Android thật.
