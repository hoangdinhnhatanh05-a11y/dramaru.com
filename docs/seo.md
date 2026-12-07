# SEO cho website DramaRU (`dramaru.com`)

## Kiến trúc SEO đã triển khai

1. **SSG (Pre-render HTML tĩnh từ Supabase lúc build)** — [web/seo.mjs](../web/seo.mjs) & [web/build.mjs](../web/build.mjs):
   - Trang phim riêng theo slug chuyển tự tiếng Nga: `/serial/<slug>/` (tất cả phim đã công bố, `< 18+` theo 436-ФЗ). Trang `/drama/?id=<uuid>` vẫn hoạt động cho link cũ / app nhưng đặt `noindex, follow` để tránh trùng lặp.
   - Trang thể loại `/zhanry/<slug>/` chỉ tạo cho các thể loại có **≥ 3 bộ phim** (tránh thin content trên Yandex).
   - Trang chủ `/` và `/catalog/` có sẵn HTML phim & liên kết nội bộ trước khi JS hydrate.
   - `/assets/seo-routes.js` ánh xạ UUID/tag → slug để mọi card/link sinh bằng JS tự trỏ về URL chuẩn.

2. **Metadata, OpenGraph & Structured Data (JSON-LD)**:
   - Tiêu đề & mô tả tiếng Nga riêng cho từng phim, thể loại và trang chính; `<link rel="canonical">` đầy đủ.
   - OpenGraph (`og:type`, `og:locale=ru_RU`, `og:image` dùng poster thật của phim hoặc `og-cover.png` 1200×630) + Twitter Card (`summary_large_image`) giúp chia sẻ Telegram/VK đẹp ngay lập tức.
   - JSON-LD tuân thủ CSP `script-src 'self'`: `WebSite` (`SearchAction`), `Organization`, `TVSeries` (`numberOfEpisodes`, `WatchAction`, `InteractionCounter`), `CollectionPage` + `ItemList`, `BreadcrumbList`, `FAQPage` (tự rút từ `/support/`).
   - `/favicon.ico` (32×32 + 64×64) ở root để tránh cảnh báo 404 trên Yandex Webmaster.

3. **Tối ưu Google & Yandex**:
   - `robots.txt`: chặn `/admin/`, `/account/`, `/login/`, `/my/`, `/pay/`, `/doc/`, `/search/`, `/watch/`, `/drama/`; thêm chỉ thị riêng Yandex (`Clean-param: ep&resume&next&sort&tag&v /` và `Host: https://dramaru.com`).
   - `sitemap.xml` có chuẩn mở rộng hình ảnh (`xmlns:image`, đính kèm poster từng phim).
   - **IndexNow**: tự tạo file `/<INDEXNOW_KEY>.txt` và tự động gửi URL mới/cập nhật lên `yandex.com/indexnow` + `api.indexnow.org/indexnow` mỗi khi có phim mới.

4. **Nginx & Tự động rebuild trên VPS**:
   - `gzip` bật thêm cho `text/javascript`, `application/xml`, `image/x-icon`.
   - `/assets/*?v=...` trả `Cache-Control: public, max-age=31536000, immutable`; `/assets/config.js` giữ `no-cache`.
   - Vhost IP `45.81.33.78` trả `X-Robots-Tag: noindex, nofollow`.
   - Timer `dramaru-seo-rebuild.timer` chạy [deploy/scripts/rebuild-web-seo.sh](../deploy/scripts/rebuild-web-seo.sh) mỗi 30 phút bằng `node:24-alpine` đọc từ Kong nội bộ (`http://127.0.0.1:8000`).

## Gắn mã xác minh Google Search Console & Yandex Webmaster

Chỉ cần điền 2 chuỗi vào `config.prod.json` (cả bản trên Mac `/Users/foc/Projects/dramaru.com/web/config.prod.json` và bản trên VPS `/srv/dramaru.com/seo/config.prod.json`):

```json
"SEO_INDEXABLE": true,
"GOOGLE_SITE_VERIFICATION": "<mã từ Google Search Console → HTML tag>",
"YANDEX_VERIFICATION": "<mã từ Yandex Webmaster → Meta tag>",
"INDEXNOW_KEY": "<chuỗi 32 ký tự hex đã tạo sẵn>"
```

Sau đó trên VPS chạy lại 1 lệnh để cập nhật ngay:

```bash
ssh dramaru.com 'systemctl start dramaru-seo-rebuild.service'
```

Rồi gửi sitemap `https://dramaru.com/sitemap.xml` trong cả **Google Search Console** và **Yandex Webmaster**.
