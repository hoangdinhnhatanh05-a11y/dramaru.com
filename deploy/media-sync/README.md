# media-sync: phim lồng tiếng từ bucket lên app

Pipeline lồng tiếng ghi kết quả vào bucket video. media-sync quét kho đó mỗi 15 phút. Tập nào mới
hoặc đã đổi thì được đóng gói HLS nhiều ngôn ngữ và đưa lên app. Không cần nhập tay.

## Nguồn

```
dramaru-video/drive/xiaohongshu/out/<Tên_Phim>/<NN>/
  video.mp4           video gốc H.264, tiếng = tiếng nền (đã tách giọng)
  background.wav      tiếng nền
  <lang>/voice.wav    giọng của ngôn ngữ: ru, en, ... ; "original" = giọng gốc
  <lang>/sub.srt      phụ đề của ngôn ngữ đó (không bắt buộc)
  metadata.json       status = "done" khi tập xong
```

Một tập được xử lý khi:
- có đủ `video.mp4`, `background.wav` và giọng của ít nhất một ngôn ngữ lồng tiếng;
- `status` trong `metadata.json` là `done`;
- không file nào đổi trong 10 phút gần nhất.

Thêm ngôn ngữ mới chỉ cần ghi `<lang>/voice.wav` và `<lang>/sub.srt` vào thư mục tập. Lần chạy
sau, tập đó được xử lý lại và có thêm ngôn ngữ mới. Video không phải tải lên lần nữa.

## Kết quả

- Bucket video:
  - `videos/<slug>/<NNN>/<mã>/video.mp4`: video không tiếng, đã đóng gói fMP4, không mã hoá lại hình.
  - `audio-<lang>.mp4` trong cùng thư mục: tiếng nền + giọng của ngôn ngữ, AAC 128 kbps.
    Tiếng nền giảm còn 30% (`MEDIA_SYNC_BACKGROUND_VOLUME`) để giọng rõ, rồi cả bản trộn được
    chuẩn hoá về -16 LUFS. Đổi cách trộn thì nâng `PIPELINE_VERSION` trong `sync.mjs`: mọi tập
    được trộn lại ở lần chạy sau.
  - Mỗi lần xử lý lại dùng một thư mục `<mã>` mới, vì CDN giữ bản cũ tới 30 ngày.
- Bucket ảnh bìa: `covers/<slug>/ep-NNN-<mã>.jpg`, khung hình ở giây thứ 2. Tập đầu của phim
  cũng là poster của phim.
- Database:
  - phim nhận theo `dramas.source_key = 'xiaohongshu/<Tên_Phim>'`;
  - tập nhận theo số thứ tự;
  - playlist, các track và phụ đề WebVTT lưu ở `episode_media`.
- Tên phim tạm lấy từ tên thư mục (`100_Likes_and_We_re_Over` → «100 Likes and We're Over»),
  cho tới khi có metadata cấp phim.
- **Metadata cấp phim** `<Tên_Phim>/metadata.json` (khối `raw`). Mỗi khi file này đổi (ETag
  khác), media-sync ghi lại:

  | metadata | ghi vào |
  | --- | --- |
  | `title_ru` | tên phim |
  | `description_ru` | mô tả |
  | `genres_ru` | thể loại (`dramas.tags`, thành «Жанры» trên web/app) |
  | `cover` | poster: tải về, mã hoá lại thành JPG rộng ≤ 600 px, đưa lên bucket ảnh |
  | còn lại (`status`, `source`, `series_url`, `book_id`, `is_ai`, `total_episodes`...) | bảng `drama_source_meta`, chỉ server đọc |

  Trường rỗng thì giữ giá trị cũ. Sửa tay trong `/admin/` được giữ tới lần metadata đổi sau.
  Metadata không bao giờ ẩn hay đăng phim. `status: rejected_subs` chỉ là kết quả subcheck
  (phụ đề in sẵn cao hơn `max_height`), mà processor vẫn che phụ đề đó. Ẩn/đăng phim, giá và
  số tập miễn phí (`paid_start` không được dùng) chỉnh trong `/admin/`.
- Phim mới được đăng ngay (`MEDIA_SYNC_PUBLISH_NEW=true`), với 5 tập miễn phí và giá mặc định
  của bảng `dramas`.

## Cách phát

`play_url` của tập là `https://api.dramaru.com/functions/v1/hls/<tập>/master.m3u8?exp=..&sig=..`.

- Master playlist có một nhóm âm thanh `aud`, mỗi ngôn ngữ một track. Ngôn ngữ mặc định là `ru`,
  `original` xếp cuối.
- Edge Function `hls` chuyển request sang hàm SQL `hls_playlist()`. Hàm này kiểm tra chữ ký,
  rồi thay `{{URI}}` trong playlist bằng link CDN đã ký.
- App và web nhận thêm `audio_tracks` và `subtitles` trong dữ liệu tập:
  - chọn ngôn ngữ lồng tiếng = chọn track âm thanh, đổi ngay mà không tải lại video;
  - phụ đề là file VTT riêng, luôn bật (không có nút tắt) và người xem chọn ngôn ngữ phụ đề độc lập với ngôn ngữ lồng tiếng;
  - cả hai lựa chọn được lưu theo từng tài khoản (`profiles.media_lang`, `profiles.subtitle_lang`, mặc định `'ru'`).
- App cũ chưa có nút chọn ngôn ngữ vẫn phát được: chúng nghe track mặc định (tiếng Nga).

## Vận hành trên server

Lệnh chạy trong `/opt/stacks/dramaru.com/deploy`.

```bash
systemctl list-timers dramaru-media-sync.timer      # lần chạy kế tiếp
journalctl -u dramaru-media-sync -n 50 --no-pager   # log lần gần nhất
systemctl start dramaru-media-sync                  # chạy ngay

docker compose --profile tools run --rm media-sync --dry-run              # xem việc sẽ làm
docker compose --profile tools run --rm media-sync --only <Tên_Phim>      # chỉ một phim
docker compose --profile tools run --rm media-sync --only <Tên_Phim> --force   # làm lại cả phim
```

Sửa `sync.mjs` xong thì build lại image:
`docker compose --profile tools build media-sync`.

Khoá S3 nằm trong `deploy/sync.env` (quyền 600, Git bỏ qua). Script chỉ đọc các khoá sau:

| Biến | Dùng cho |
| --- | --- |
| `YC_SYNC_KEY_ID`, `YC_SYNC_SECRET` | liệt kê, đọc nguồn và ghi kết quả ở bucket video |
| `YC_S3_KEY_ID`, `YC_S3_SECRET`, `YC_COVERS_BUCKET`, `YC_COVERS_BASE_URL` | ảnh bìa |

Tuỳ chọn khác đặt trong `deploy/.env`, mặc định ghi trong `docker-compose.yml`:

| Biến | Ý nghĩa |
| --- | --- |
| `MEDIA_SYNC_SRC_PREFIX` | thư mục nguồn |
| `MEDIA_SYNC_DEFAULT_LANG` | ngôn ngữ mặc định |
| `MEDIA_SYNC_INCLUDE_ORIGINAL=false` | bỏ giọng gốc |
| `MEDIA_SYNC_PUBLISH_NEW=false` | phim mới chưa đăng, đợi duyệt trong `/admin/` |

Kiểm tra trên máy: `cd deploy/media-sync && npm ci && npm test`.

## Web

Web phát HLS bằng hls.js. hls.js tải video và âm thanh từ `video.dramaru.com` bằng fetch, nên
tài nguyên CDN phải bật CORS cho `https://dramaru.com`:
Cloud CDN → tài nguyên → «HTTP-заголовки и методы» → CORS.
Khi chưa bật, tập lồng tiếng không phát được trên web, còn app iOS/Android không bị ảnh hưởng.
Phụ đề lấy qua `api.dramaru.com`, nơi Kong đã bật CORS.
