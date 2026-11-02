# Email DramaRU

## SMTP đang dùng

DramaRU dùng cùng hộp thư SMTP với `WB_web_bot`:

- Host `smtp.yandex.com`, cổng `465`, TLS có kiểm tra chứng chỉ.
- Người gửi `DramaRU <aadcvietnam@yandex.ru>`.
- Username/password nằm trong `deploy/.env` trên server, quyền `600`.
- Supabase Auth gửi mã đăng ký/đăng nhập, xác nhận và đổi email bằng mẫu tiếng Nga.
- Worker `email-worker` gửi thư xác nhận thanh toán riêng của DramaRU.

Thông số SMTP được lấy từ container WB đang chạy; cấu hình WB giữ nguyên.
Nếu đổi/revoke app password của hộp thư, cập nhật cả hai dự án. Muốn gửi bằng
`noreply@dramaru.com`, cần cấu hình mailbox/domain với nhà cung cấp trước.

Yandex Mail công bố giới hạn 500 người nhận trong 24 giờ và có thể hạ giới hạn
khi phát hiện thư hàng loạt/mẫu lặp. Đây là hộp thư dùng chung, không phải dịch vụ
transactional email chuyên dụng. Khi tăng tải, chuyển sang SMTP giao dịch riêng
(ví dụ Postbox đã được dự án hỗ trợ). Nguồn:
[cấu hình SMTP](https://yandex.com/support/yandex-360/customers/mail/en/mail-clients/others),
[giới hạn gửi](https://yandex.com/support/yandex-360/customers/mail/en/web/letter/create/troubleshooting).

Giới hạn ban đầu trong DramaRU: Auth 30 email/giờ, xác nhận thanh toán 20 email/giờ.
Đây là giới hạn riêng từng luồng, không đặt trước quota Yandex và không bao gồm lượng gửi của WB.

## Xác nhận thanh toán

Migration `20261101000100_payment_confirmation_emails.sql` thêm hàng đợi
`public.payment_email_outbox`. Khi `confirm_payment_order()` chuyển đơn sang `paid`
với trạng thái ngân hàng `CONFIRMED`, trigger tạo một mục trong cùng transaction.
Nếu transaction thất bại, mục email cũng rollback. Chỉ email đã xác nhận của người mua
được dùng; số tiền và tên gói lấy từ dữ liệu đơn đã chốt.

- `order_id` unique: thông báo ngân hàng lặp và đối soát GetState không tạo thêm thư.
- Lỗi SMTP không làm chậm hoặc hủy việc ghi nhận thanh toán/cấp quyền xem.
- Worker đọc mỗi 30 giây, tối đa 20 thư được chấp nhận/giờ; mỗi mục có lease riêng.
- Lỗi tạm thời được thử lại tối đa 8 lần, khoảng chờ tăng từ 1 phút đến tối đa 1 giờ.
- Địa chỉ bị từ chối vĩnh viễn dừng ở `failed`; lỗi không ghi email/password vào log.
- Đơn đã hoàn tiền hoặc người mua đổi/xóa email trước khi worker xử lý sẽ được bỏ qua.
- Xóa tài khoản sẽ xóa bản sao email trong hàng đợi. Các mục đã kết thúc giữ tối đa 30 ngày.
- Thư có HTML + plain text tiếng Nga: gói mua, số tiền, mã đơn, thời gian và link tài khoản.
  Đây là xác nhận của DramaRU, không thay thế чек do T-Kassa gửi.

SMTP không hỗ trợ transaction chung với Postgres. Nếu SMTP đã nhận thư nhưng worker
mất kết nối trước khi ghi `sent`, quá hạn lease 10 phút có thể dẫn tới gửi lại.
Message-ID ổn định hỗ trợ nhận diện thư trùng; không cam kết exactly-once khi sự cố xảy ra tại ranh giới này.

## Vận hành

```bash
cd /opt/stacks/dramaru.com/deploy
docker compose ps auth email-worker
docker compose logs --tail 50 email-worker
```

Biến trong `.env`:

```dotenv
PAYMENT_EMAIL_ENABLED=true
PAYMENT_EMAIL_MAX_PER_HOUR=20
```

Đổi SMTP hoặc công tắc gửi xong chạy:

```bash
docker compose up -d --wait auth email-worker
```

Xem trạng thái trong Studio bằng tài khoản quản trị:

```sql
select status, count(*) from public.payment_email_outbox group by status;
select id, order_id, status, attempts, last_error_code, sent_at
from public.payment_email_outbox order by created_at desc limit 50;
```

API `anon`/`authenticated` không được xem hàng đợi hoặc gọi RPC claim/finish.
Worker không mở cổng mạng, chạy user không đặc quyền, filesystem chỉ đọc; secret được
truyền qua environment. Hàng đợi nằm trong database nên được sao lưu cùng backup hằng ngày.

## Kiểm tra

```bash
python3 -m unittest discover -s deploy/tests -v
```

SQL integration: `backend/tests/payment-emails.sql`; chỉ chạy trên database thử với
hàng đợi trống. Tất cả dữ liệu thử nằm trong transaction và được rollback. Kiểm tra:
đơn chưa trả/sai số tiền/email chưa xác nhận, webhook lặp, claim/lease, retry/backoff,
giới hạn giờ, hoàn tiền, xóa tài khoản và quyền truy cập.

Lệnh sau **gửi một thư thật** tới địa chỉ được chỉ định, gắn nhãn `[ТЕСТ]` và ghi rõ
không phát sinh thanh toán; không tạo đơn hoặc cộng VIP/xu:

```bash
docker compose exec -T email-worker python /app/payment_email_worker.py --send-test YOUR_EMAIL
```

T-Kassa chưa có terminal/password production trên server. Worker đã sẵn sàng xử lý
đơn được xác nhận về sau; chưa thực hiện một thanh toán ngân hàng thật để thử luồng này.

Ngày 01/11/2026 đã kiểm tra TLS/SMTP login, gửi OTP qua Supabase Auth và gửi thư mẫu
thanh toán `[ТЕСТ]` tới địa chỉ do chủ dự án cung cấp. SMTP đã chấp nhận gửi; chưa xác minh
vị trí thư trong Inbox/Spam của người nhận. Cả 6 unit test đều đạt trên Python của container,
SQL integration đạt trên server và rollback toàn bộ fixture. Không còn tài khoản/đơn thử.
Worker hiện bật và healthy; backup đã bao gồm bảng hàng đợi mới.
