# Website preview — 01/11/2026

Mã nguồn ở `/opt/stacks/dramaru.com`, website preview ở `/srv/dramaru.com/web-preview`.
Website đã mở công khai qua IP tại <https://45.81.33.78/>; không cần kết nối SSH.
Bản public nằm ở `/srv/dramaru.com/web-public`, build bằng `config.server.json`.
Bản qua SSH bên dưới là địa chỉ nội bộ riêng. Tên miền chưa được chuyển; thanh toán vẫn tắt.

```bash
ssh -N -L 8080:127.0.0.1:8080 dramaru.com
```

Mở `http://127.0.0.1:8080`. Giao diện tiếng Nga có trang chủ, danh mục, tìm kiếm,
chi tiết/tập phim, đăng nhập bằng email, tài khoản, lịch sử thanh toán, VIP và hỗ trợ.

## Nội dung S3 hiện có

- Video: bucket `dramaru-video`; ảnh bìa: `dramaru-covers`.
- CDN đang dùng: `https://video.dramaru.com` (từ 02.11.2026); `https://video.dramaru.aadc.ru` là tên
  miền cũ, giữ trong thời gian chuyển. Chi tiết: `deploy/dramaru.com.md`, mục «CDN video».
- Đã đưa 3 video ở `videos/me-vo-va-con-dau/ep-001.mp4` đến `ep-003.mp4` vào database mới.
- Tên và mô tả giữ nguyên dữ liệu chủ dự án đã nhập: `Mẹ vợ và con dâu`,
  `đang đánh nhau cực kỳ căng`. Ảnh bìa lấy từ S3.
- Không tự đổi tên, mô tả hay gắn nhãn nội dung thử nghiệm. Khi nội dung chưa rõ,
  hỏi chủ dự án trước khi thay đổi.
- Thẻ và tên tập cũng khớp dữ liệu gốc; không giữ các giá trị tự thêm `Предпросмотр` hay `Видео N`.
- Giữ 1 tập miễn phí để kiểm tra phát video, 2 tập khóa để kiểm tra quyền VIP.
- Đường dẫn video trả cho khách là URL CDN có chữ ký. Khóa CDN chỉ nằm trong database;
  khóa S3 cho upload nằm trong `deploy/functions.env` (600), không nằm trong website/Git.

Đã xác minh quyền đọc từng object đã biết và link CDN trả video. Khóa uploader hiện
không có quyền liệt kê toàn bộ bucket; không thay đổi chính sách bucket hay quyền IAM.

**Bổ sung phim:** chỉ tải file vào S3 chưa tự tạo phim/tập trong danh mục. Có thể dùng
trang `/admin/` sau khi cấp quyền cho tài khoản quản trị, hoặc dùng công cụ import CSV
đã có trong `backend/scripts/import-csv.mjs`. Cần metadata: tên phim, mô tả, ảnh bìa,
nhãn tuổi, số tập miễn phí; từng tập cần số thứ tự và `video_path` trong bucket.
Xem `docs/admin-panel.md` và `docs/video-pipeline.md`. Chưa kiểm tra upload từ domain
công khai mới; cần xác nhận CORS của bucket cho domain đó khi mở quản trị.

## Trạng thái mở bán

Theo chủ dự án, chủ thể kinh doanh chưa được chốt:

- `web/config.prod.json` và `config.preview.json`: `CHECKOUT_ENABLED=false`.
- Server `deploy/functions.env`: `TKASSA_CHECKOUT_ENABLED=false`; API từ chối tạo đơn mới.
- Giao diện không gắn nhãn bản thử/bản xem trước hoặc lời hứa sắp ra mắt.
  Khi thanh toán bị tắt, trang VIP chỉ hiển thị trạng thái chức năng không khả dụng.
  Chân trang hiển thị những thông tin đã được nhập, không thêm chỉ dẫn biên tập vào trường trống.
- Email hỗ trợ hiện là hộp thư thật `aadcvietnam@yandex.ru`.
- Điều khoản và chính sách vẫn là bản nháp; build `--release` tiếp tục chặn dữ liệu thiếu.
- Bản preview có `noindex` và `robots.txt` chặn lập chỉ mục.

Trước khi công khai: hoàn thiện thông tin chủ sở hữu/người bán và văn bản pháp lý,
cấu hình terminal T-Kassa, xác nhận nội dung/giá chính thức, trỏ DNS, build release
và bật Caddy public theo `dramaru.com.md`. Chỉ bật hai cờ checkout sau khi các mục này hoàn tất.

## Kiểm tra đã thực hiện

- 19 kiểm thử web đạt; TypeScript của `tkassa-init` được `deno check` xác nhận.
- 27 trang HTML trả 200 và có CSP; route không tồn tại và route `/doc/` trả đúng trang 404 riêng.
- Video S3 phát trong trình duyệt (`readyState=4`, thời gian phát tăng); tập khóa không phát.
- Giao diện desktop và chiều rộng khoảng 391 CSS px được kiểm tra trực tiếp.
- Trang VIP không cho gửi thanh toán, kể cả khi submit form bằng script.
- API có JWT hợp lệ trả `503 CHECKOUT_PAUSED`; không tạo đơn; tài khoản QA đã được xóa.
- Lịch sử thanh toán lấy tên gói đã chốt trong đơn; lỗi tải ví không bị hiển thị thành hết VIP.
- Tìm kiếm bỏ kết quả cũ nếu yêu cầu mới đã bắt đầu.

Chưa thực hiện thanh toán ngân hàng thật. Chưa phát hành công khai hoặc khẳng định
các văn bản pháp lý đã hoàn thiện. Bản backup preview trước đợt sửa nằm tại
`/srv/dramaru.com/web-preview-before-finish`.
