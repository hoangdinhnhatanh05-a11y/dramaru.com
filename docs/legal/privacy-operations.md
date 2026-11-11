# Vận hành chính sách riêng tư DramaRU

Ngày cập nhật: 04.11.2026. Tài liệu nội bộ, không nằm trong danh sách trang pháp lý được build.

Chính sách công khai nằm ở `ru/privacy-policy.md`. Tên ứng dụng và email liên hệ đã có;
chủ dự án muốn tự điền thông tin cá nhân/pháp nhân sau. Điền `SELLER_NAME`, `SELLER_INN`,
`SELLER_OGRNIP`, `SELLER_ADDRESS` trong cấu hình web production rồi build lại để hiện thông tin
ở chân trang. Không điền dữ liệu giả, không coi tên thương hiệu là tên pháp lý đã được xác minh.
Chủ dự án xác nhận hạ tầng Yandex; không công khai IP, tên tài khoản, khóa hay vị trí file secrets.

## Yêu cầu xóa dữ liệu

Đầu mối hiện tại: vietaifuture@gmail.com. Trang hướng dẫn công khai:
`https://dramaru.com/doc/support/#delete-account`. API xóa ngay `delete_my_account()` vẫn bị tắt
(migration `20261103000100_registered_accounts.sql`).

### Yêu cầu gửi từ app (migration `20261111000100_account_deletion_requests.sql`)

Hồ sơ → «Удалить аккаунт» gọi `request_account_deletion()`: ghi một dòng `pending` vào
`account_deletion_requests` với hạn `due_at` = 30 ngày. Tài khoản vẫn dùng được, Hồ sơ hiện hạn xóa
và nút «Отменить удаление». Người vận hành xử lý trước hạn ở **`/admin/` → «Удаление аккаунтов»**
(gõ lại email tài khoản để xác nhận; xem [docs/admin-panel.md](../admin-panel.md)), hoặc trong Studio
(SQL chạy bằng postgres):

```sql
-- yêu cầu đang chờ, hạn gần nhất trước
select id, email, source, requested_at, due_at from public.account_deletion_requests
 where status = 'pending' order by due_at;
-- thực hiện một yêu cầu
select public.admin_execute_account_deletion('<id>');
```

`admin_execute_account_deletion` xóa `auth.users` (kéo theo hồ sơ, xu, ВИП, mở khóa, yêu thích,
lịch sử, tín hiệu gợi ý, đăng ký push, hàng đợi email) và `auth.audit_log_entries` của người đó.
`payment_orders`, `purchases`, `consents`, `episode_reports` giữ lại với `user_id = null`. Dòng yêu cầu
chuyển `done`, xóa email liên hệ, lưu `snapshot` (số xu, hạn ВИП, số đơn và tổng tiền đã trả) để xử lý
khiếu nại hoàn tiền. Hàm từ chối tài khoản demo App Review (`DEMO_ACCOUNT`) và admin (`ADMIN_ACCOUNT`):
với tài khoản demo, chỉ hủy yêu cầu (`update ... set status='canceled', canceled_at=now()`).
Sau khi khôi phục backup, chạy lại các yêu cầu `done` có `processed_at` mới hơn bản backup.

### Rút đồng ý xử lý dữ liệu cá nhân trong app (152-ФЗ điều 9 khoản 2)

Hồ sơ → «Отозвать согласие на обработку данных» (từ bản 1.0.3 (10)), có hộp thoại xác nhận:
- **Tài khoản đã đăng ký**: gửi yêu cầu xóa tài khoản như «Удалить аккаунт» (dòng `pending`, hạn 30 ngày,
  xử lý như mục trên), rồi ghi `consents` loại `pd_processing`, `granted = false`, kết thúc phiên trên máy
  và quay về màn hình đồng ý. Gửi yêu cầu xóa thất bại (mất mạng) thì không rút gì cả. Nếu người dùng đồng ý
  lại và đăng nhập trước khi bị xóa, họ có thể hủy yêu cầu trong Hồ sơ.
- **Khách**: ghi việc rút đồng ý, kết thúc phiên trên máy, quay về màn hình đồng ý. Tài khoản khách ẩn
  danh trên server còn lại (chỉ có mã khách và nhật ký đồng ý). Chưa có tác vụ tự dọn tài khoản khách cũ.
- Server: ghi rút `pd_processing` xóa luôn tín hiệu gợi ý và thể loại yêu thích (`record_consent`).
- Trên web, việc rút đồng ý vẫn qua email hỗ trợ (`/account/`); xử lý như yêu cầu xóa qua email bên dưới.

### Yêu cầu gửi qua email

Đây là quy trình hỗ trợ thủ công.
Không được thông báo cho người dùng là dữ liệu đã xóa khi chỉ tiếp nhận yêu cầu.

1. Theo dõi hộp thư, ghi ngày nhận và nội dung yêu cầu. Kiểm tra quyền sở hữu bằng email
   tài khoản hoặc cách xác minh phù hợp, không yêu cầu gửi mã đăng nhập hay mật khẩu.
2. Xác định phạm vi, thông báo về quyền xem/monetary entitlement bị mất và xử lý yêu cầu
   hoàn tiền nếu có. Tách dữ liệu phải giữ theo nghĩa vụ pháp luật hoặc tranh chấp;
   ghi rõ căn cứ và thời hạn, không giữ toàn bộ dữ liệu chỉ vì có một đơn hàng.
3. Người vận hành có thẩm quyền thực hiện xóa bằng công cụ quản trị phù hợp.
   Kiểm tra quan hệ `ON DELETE CASCADE` và `ON DELETE SET NULL` trước khi thao tác:
   nhật ký đồng ý, thanh toán và nội dung tự do trong báo lỗi có thể còn thông tin nhận diện
   ngay cả khi `user_id` đã null. Xóa/ẩn danh phần không còn căn cứ lưu, bao gồm thư hỗ trợ,
   đăng ký push, hàng đợi và các bản trích xuất ngoài cơ sở dữ liệu.
4. Ghi nhận yêu cầu đã thực hiện để áp dụng lại sau khi khôi phục backup, kiểm tra kết quả
   và trả lời người dùng. Giữ hồ sơ thực hiện tối thiểu cần thiết với quyền truy cập hạn chế.

Chính sách nêu thời hạn trả lời yêu cầu dữ liệu 10 ngày làm việc, gia hạn tối đa 5 ngày làm
việc khi luật cho phép và có thông báo; thời hạn hủy thông thường 30 ngày tính từ căn cứ
tương ứng. Đây là trách nhiệm vận hành, không phải bằng chứng hệ thống đã có cron xóa.

## Dữ liệu và thời gian lưu

- Backup local đang giữ 7 ngày, tối thiểu 3 bản; bucket có lifecycle current/noncurrent
  riêng 30 ngày. Khi backup dừng hoặc có bản lưu thủ công, các mốc đó không bảo đảm mọi
  dữ liệu biến mất trong 30 ngày. Phải xử lý các bản còn lại khi có yêu cầu và áp dụng
  lại yêu cầu đã hoàn thành sau restore. Không hứa xóa tức thì mọi backup.
- Queue Web Push và email có cleanup khi worker chạy; không gọi đó là xóa đúng giờ
  bất kể worker hoạt động hay không. Log Docker xoay theo dung lượng, không có TTL theo ngày.
- Không còn tuyên bố tự động xóa guest sau 12 tháng, log sau 6 tháng hoặc bảo toàn nhật ký
  đúng 3 năm vì chưa có cơ chế vận hành được xác minh cho các cam kết đó.
- SMTP gửi mã đăng nhập/thư dịch vụ vẫn là Yandex Mail; hộp thư tiếp nhận hỗ trợ và yêu cầu dữ liệu là Google Gmail. Web Push dùng dịch vụ của Google/Mozilla/Apple/Microsoft;
  không mô tả toàn bộ luồng dữ liệu là chỉ ở Nga hoặc không có chuyển dữ liệu ra nước ngoài.
- Đăng ký/thông báo với cơ quan quản lý, điều kiện chuyển dữ liệu ra nước ngoài, căn cứ
  pháp lý, quốc gia đặt tài nguyên và danh tính chủ thể cần được người vận hành xác minh;
  việc cập nhật trang không tự hoàn thành các thủ tục này.

Nguồn đối chiếu ngày 04.11.2026:

- Google Play, User Data: https://support.google.com/googleplay/android-developer/answer/10144311
- Google Play, Account deletion: https://support.google.com/googleplay/android-developer/answer/13327111
- 152-ФЗ, nội dung do Минтруд công bố: https://mintrud.gov.ru/docs/laws/130

Không tự bật lại API xóa tài khoản hoặc thay đổi các luồng mua hàng khi chỉ cập nhật văn bản.
