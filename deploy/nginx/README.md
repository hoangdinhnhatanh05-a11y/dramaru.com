# Nginx tại /opt/stacks/nginx

Stack riêng phục vụ HTTPS cho DramaRU. Nginx 1.30.6 và Certbot 5.9.0 dùng Docker
images chính thức, cố định digest trong `docker-compose.yml`.

- Website: `https://dramaru.com`; API: `https://api.dramaru.com`.
- `https://www.dramaru.com` chuyển về tên miền chính.
- Địa chỉ IP dự phòng: `https://45.81.33.78`, có chứng chỉ IP riêng.
- Static domain: `/srv/dramaru.com/web-domain`; bản IP: `web-public`.
- API chuyển tới `dramaru-kong:8000` qua network `nginx-proxy`; chỉ Kong nối network này.
- Postgres/Studio/Kong không công bố thêm cổng ra internet.
- Caddy công khai đã dừng. `COMPOSE_PROFILES` của stack DramaRU để trống;
  không chạy profile `public` hoặc `server-ip` cùng Nginx. Caddy preview nội bộ vẫn ở 127.0.0.1:8080.

## Quản lý

```bash
cd /opt/stacks/nginx
docker compose ps
docker compose exec nginx nginx -t
docker compose exec nginx nginx -s reload
docker compose logs --tail 50 nginx
```

Mỗi website thêm một file trong `conf.d/`, volume static hoặc upstream/network riêng.
Tên `dramaru-kong` tránh trùng với các stack khác. Nginx dùng Docker DNS để tự nhận
địa chỉ Kong mới khi container được tạo lại. Header IP khách được ghi đè, không lấy
`X-Forwarded-For` do người gọi tự gửi.

## HTTPS và gia hạn

Certbot dùng HTTP-01 qua `/.well-known/acme-challenge/`. Chứng chỉ nằm trong
`certbot/conf`; Nginx đọc bản đã kiểm tra tại `tls/`. Cả hai thư mục chứa khóa riêng,
không commit hoặc chép về frontend. Sao lưu cùng cấu hình stack với quyền truy cập hạn chế.

`nginx-certbot-renew.timer` kiểm tra mỗi 4 giờ (có lệch ngẫu nhiên tối đa 15 phút),
phù hợp chứng chỉ IP ngắn hạn. Script kiểm tra hạn chứng chỉ, hostname/IP và cặp khóa,
rồi kiểm tra cấu hình Nginx trước khi reload. Container vẫn phục vụ trong lúc gia hạn.

```bash
systemctl status nginx-stack.service
systemctl list-timers nginx-certbot-renew.timer
systemctl start nginx-certbot-renew.service
journalctl -u nginx-certbot-renew.service -n 30 --no-pager
# Kiểm tra renewal với CA staging; không thay chứng chỉ đang phục vụ:
docker compose --profile tools run --rm certbot renew --dry-run --non-interactive --no-random-sleep-on-renew
```

Lần chuyển từ Caddy: dùng tạm các chứng chỉ Caddy còn hợp lệ trong `tls/`, kiểm tra
Nginx trên cổng loopback 18080/18443, rồi dừng Caddy và cho Nginx giữ 80/443.
Sau đó chạy `python3 bin/issue-certificates.py` để Certbot quản lý hai chứng chỉ: một
chứng chỉ SAN cho website/www/API và một chứng chỉ IP. Script chỉ kích hoạt virtual host
www/API sau khi chứng chỉ đã hợp lệ, bằng file `conf.d/dramaru-aliases-managed.conf`.
`.env` của stack Nginx chỉ cần `ACME_EMAIL`, quyền 600; không sao chép JWT/SMTP secrets vào đây.

Nguồn cấu hình được lưu tại `deploy/nginx` trong repo DramaRU. Cập nhật bằng
`rsync -a --exclude __pycache__ deploy/nginx/ dramaru.com:/opt/stacks/nginx/`;
không dùng `--delete` lên thư mục chứa chứng chỉ.
