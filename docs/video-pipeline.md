# Đưa phim lên Yandex Cloud: từ file video đến app

> **Phim lồng tiếng nhiều ngôn ngữ** (kho `drive/xiaohongshu/out/` trong bucket video) không
> làm theo tài liệu này: media-sync trên server tự đưa lên app mỗi 15 phút, phát bằng HLS với một
> track âm thanh cho mỗi ngôn ngữ cùng phụ đề. Xem [deploy/media-sync/README.md](../deploy/media-sync/README.md).

Tài liệu này dành cho chủ app, làm lần lượt từ trên xuống. Phần 1 đến 4 chỉ làm một lần.
Phần 5 đến 7 làm mỗi khi có phim mới.

> Có trang quản trị `/admin/` (xem docs/admin-panel.md) làm sẵn phần 5–7 bằng trình duyệt:
> chọn file video là trang tự tải lên bucket, tự chụp ảnh bìa và nhập vào database.
> Phần 5–7 dưới đây vẫn cần khi muốn nén video theo chuẩn (`npm run videos:prepare`) hoặc nhập số lượng lớn bằng CSV.

## Video đi qua những đâu

```
máy của bạn                Yandex Object Storage        Yandex Cloud CDN              app
prepare-videos.sh  ──────► bucket phim-video ─────────► video.example.ru ◄──────────  (link có chữ ký,
(ffmpeg: MP4 720x1280)     (chỉ CDN đọc được)          (Доступ по защищённому         hết hạn sau 6 giờ)
upload-videos.mjs  ──────► bucket phim-covers ──► CDN ảnh ────────────────────────►  ảnh bìa (link thường)
                                                                                      ▲
import-csv.mjs ──────────► Supabase: bảng episodes.video_path ── get_drama_list() ────┘
                           (server ký link cho tập đã mở khóa; tập đang khóa không có link)
```

- **Bucket `phim-video`** chứa video. Người ngoài tải thẳng từ bucket sẽ bị chặn, chỉ máy chủ CDN đọc được.
- **CDN** chỉ phát video khi link có `?md5=...&expires=...` đúng. Link này do server tạo bằng khóa bí mật,
  và chỉ tạo cho người đã mở khóa tập (tập miễn phí, VIP, hoặc đã trả xu). Link hết hạn sau 6 giờ,
  nên chia sẻ link ra ngoài cũng không dùng được lâu.
- **Bucket `phim-covers`** chứa ảnh bìa tập và poster phim, để công khai vì ai cũng được xem ảnh bìa.

Tên bucket và tên miền trong tài liệu (`phim-video`, `phim-covers`, `video.example.ru`) chỉ là ví dụ.
Tên bucket là duy nhất trên toàn Yandex Cloud, nên bạn sẽ phải chọn tên khác.

---

## 1. Chuẩn bị máy

```bash
brew install ffmpeg          # có cả ffprobe; kiểm tra: ffmpeg -version
cd "/Volumes/MSI/phim ngắn AI/backend"
npm install                  # cài @aws-sdk/client-s3 và @supabase/supabase-js cho các script
```

Nên cài thêm [Yandex Cloud CLI](https://yandex.cloud/ru/docs/cli/quickstart) (`yc`) để xóa bộ nhớ đệm CDN khi thay video.

## 2. Tạo bucket và khóa tải lên

Vào [console.yandex.cloud](https://console.yandex.cloud), chọn thư mục (folder) của dự án.

1. **Object Storage → Создать бакет**, phần quyền truy cập công khai (sau này sửa ở
   bucket → «Настройки» → «Основные» → khối «Доступ»):
   - `phim-video`: đọc đối tượng («на чтение объектов») = **«Для всех»**; danh sách đối tượng và đọc cài đặt
     = **«С авторизацией»**. Cách bật «Для всех» rồi dùng chính sách bucket ở bước 3 để chỉ cho dải IP của CDN đọc
     là cách Yandex hướng dẫn: nếu đọc đối tượng để «С авторизацией», Object Storage chặn CDN trước khi xét chính sách.
     **Phải làm xong bước 3 ngay sau đó**, trước khi tải video lên.
   - `phim-covers`: đọc đối tượng = **«Для всех»**, hai mục còn lại = **«С авторизацией»**.
2. **Identity and Access Management → Сервисные аккаунты → Создать**: tên `video-uploader`,
   vai trò **`storage.uploader`** (tải lên và đọc, không xóa được, không sửa được cài đặt bucket).
   Ghi lại **ID** của tài khoản này (dạng `aje...`), bước 3 sẽ cần.
3. Mở `video-uploader` → **Создать новый ключ → Создать статический ключ доступа**.
   Yandex chỉ hiện «Секретный ключ» **một lần**: lưu ngay vào file `~/.phim-video.env` (ngoài thư mục dự án,
   không đưa lên git):

   ```bash
   # ~/.phim-video.env  — chỉ để trên máy của bạn
   YC_S3_KEY_ID=YCAJ...            # Идентификатор ключа
   YC_S3_SECRET=YCM...             # Секретный ключ
   YC_BUCKET=phim-video
   YC_COVERS_BUCKET=phim-covers
   YC_COVERS_BASE_URL=https://images.dramaru.com  # tên miền CDN ảnh của server hiện tại
   ```

## 3. Chỉ cho CDN đọc bucket video

Theo hướng dẫn chính thức
[Как ограничить доступ к бакету диапазоном IP-адресов Cloud CDN](https://yandex.cloud/ru/docs/troubleshooting/cdn/how-to/permit-bucket-access-only-to-cdn-networks):

1. Tải script `cdn-bucket-policy.py` trong trang trên rồi chạy:

   ```bash
   python3 cdn-bucket-policy.py --bucket phim-video \
     --source https://tech.cdn.yandex.net/prefixes/yc.json > policy.json
   ```

   Script lấy danh sách dải IP hiện tại của Cloud CDN và ghi ra quy tắc
   «chỉ cho phép `s3:GetObject` từ các dải IP này».

2. Mở `policy.json`, thêm vào mảng `"Statement"` một quy tắc cho tài khoản `video-uploader`. Khi bucket đã có
   chính sách, yêu cầu nào không khớp quy tắc nào thì bị từ chối, nên script tải lên cũng cần được ghi tên:

   ```json
   {
     "Sid": "video-uploader",
     "Effect": "Allow",
     "Principal": { "CanonicalUser": "<ID tài khoản video-uploader>" },
     "Action": ["s3:GetObject", "s3:PutObject"],
     "Resource": "arn:aws:s3:::phim-video/*"
   }
   ```

   Nếu muốn xem file trong console, thêm một quy tắc tương tự với ID tài khoản Yandex của bạn.

3. Áp dụng: bucket `phim-video` → **Безопасность → Политика доступа**, dán nội dung `policy.json`, lưu.
   Hoặc: `yc storage bucket update --name phim-video --policy-from-file policy.json`.

4. **Mỗi tháng chạy lại bước 1–3**: Yandex thỉnh thoảng thêm dải IP mới cho CDN. Nếu danh sách cũ,
   máy chủ CDN mới sẽ bị bucket từ chối và một số khán giả không xem được video.

Kiểm tra: mở `https://storage.yandexcloud.net/phim-video/<một file đã tải lên>` trong trình duyệt phải báo
**Access Denied**.

## 4. Tạo CDN và đặt khóa bí mật

Bạn cần một tên miền riêng, ví dụ `video.example.ru`.

1. **Cloud CDN → Создать ресурс**:
   - «Запрос контента»: «Из одного источника», «Тип источника»: **Бакет** → chọn `phim-video`.
   - «Доменное имя»: `video.example.ru`. Sau khi tạo, thêm bản ghi **CNAME** cho tên miền này trỏ tới
     địa chỉ Yandex đưa ra (`...topology.gslb.yccdn.ru`) ở nơi quản lý tên miền.
   - «Тип сертификата»: «Сертификат из Certificate Manager»: xin chứng chỉ Let's Encrypt miễn phí
     cho `video.example.ru` trong Certificate Manager (cùng thư mục).
   - «Заголовок Host»: để mặc định. Nếu CDN báo lỗi 403/404 dù file có trong bucket, chọn «Свое значение»
     và nhập `phim-video.storage.yandexcloud.net`.
2. Tab **Кеширование**:
   - «Кеширование в CDN»: bật, «Как у источника» (script tải lên đặt sẵn `Cache-Control` 30 ngày cho video).
   - «Кеширование query-параметров»: **«Не кешировать»**. Mỗi link có `md5`/`expires` khác nhau. Nếu
     để tính tham số vào bộ nhớ đệm, mỗi khán giả sẽ thành một bản sao riêng và CDN phải tải lại từ bucket.
   - Bật **«Сегментация больших файлов»** cho video lớn hơn 10 MB.
3. Nghĩ ra một **khóa bí mật** dài 6–32 ký tự, chỉ dùng chữ Latinh, số, `_` và `-`, ví dụ tạo bằng
   `openssl rand -base64 24 | tr -dc 'A-Za-z0-9' | cut -c1-32`.
   Chỉnh sửa tài nguyên CDN → bật **«Доступ по защищённому токену»** → «Секретный ключ» = khóa đó,
   «Ограничение доступа по IP-адресу» = **«Без ограничений»** → «Сохранить».
   CDN cần tối đa 15 phút để áp dụng. Từ lúc này link không có chữ ký đều bị từ chối
   ([tài liệu](https://yandex.cloud/ru/docs/cdn/operations/resources/enable-secure-token)).
4. Đặt **cùng khóa đó** vào server. Trên Supabase Studio của máy chủ: **Table Editor → app_settings**,
   sửa cột `value` của 3 dòng. Giá trị là JSON nên chữ phải nằm trong dấu ngoặc kép:

   | key | value | ý nghĩa |
   |---|---|---|
   | `cdn_base_url` | `"https://video.example.ru"` | tên miền CDN, không có `/` ở cuối |
   | `cdn_secure_token` | `"khóa-bí-mật-ở-bước-3"` | phải giống hệt «Секретный ключ» của CDN |
   | `cdn_link_ttl_seconds` | `21600` | link sống bao lâu (giây), mặc định 6 giờ |

   Hoặc chạy trong **SQL Editor**:

   ```sql
   update public.app_settings set value = to_jsonb('https://video.example.ru'::text) where key = 'cdn_base_url';
   update public.app_settings set value = to_jsonb('khóa-bí-mật-ở-bước-3'::text) where key = 'cdn_secure_token';
   ```

   Database tự từ chối giá trị sai, ví dụ khóa ngắn hơn 6 ký tự hoặc thiếu `https://`.
   App không bao giờ đọc được dòng `cdn_secure_token`. Đừng ghi khóa này vào code, git hay chat.

Khi `cdn_base_url` hoặc `cdn_secure_token` còn để `""`, server phát theo cột `video_url` như cũ.
Phim mẫu và máy phát triển vẫn chạy bình thường.

## 5. Chuẩn bị video (mỗi lần có phim mới)

Xếp file gốc theo thư mục, **tên thư mục = tên phim, viết y hệt** cột `title` trong `dramas.csv`:

```
~/Phim/nguon/
  Тайная жена миллиардера/
    1.mp4   2.mp4   3.mp4 ...          (hoặc "Серия 1.mp4", "ep01.mov", "Tập 1.mkv")
    poster.jpg                          (không bắt buộc: poster phim, ảnh dọc)
  Мой властный муж/
    ...
```

Số tập lấy từ **con số cuối cùng** trong tên file. Vì vậy đừng đặt tên kiểu `tap1_1080p.mp4`, vì script sẽ
hiểu đó là tập 1080. Script in ra từng dòng `tập N <- tên file` để bạn soát lại.

```bash
cd "/Volumes/MSI/phim ngắn AI/backend"
npm run videos:prepare -- ~/Phim/nguon ~/Phim/da-xu-ly
# phim quay ngang (orientation = ngang trong dramas.csv):
npm run videos:prepare -- ~/Phim/nguon-ngang ~/Phim/da-xu-ly --ngang
```

Kết quả nằm ở `~/Phim/da-xu-ly/<tên phim>/`: `ep-001.mp4`, `ep-001.jpg` (ảnh bìa lấy ở giây thứ 1), `poster.jpg`.
Video ra là MP4 H.264 High, tiếng AAC 128 kbps, khung dọc 720x1280, chất lượng CRF 23, bitrate tối đa 2,5 Mbps,
tối đa 30 khung hình/giây. Thông tin đầu file được đặt lên trước (`+faststart`) nên app phát được ngay khi
đang tải. Video quay điện thoại bị xoay được tự xoay đúng chiều. Video có tỉ lệ khác 9:16 được thêm viền
đen; muốn cắt cho đầy khung thì thêm `--cat`.
Các tùy chọn khác: `--crf 21` (đẹp hơn, nặng hơn), `--maxrate 3000k`, `--force` (làm lại tất cả).
Chạy lại lệnh chỉ xử lý file mới hoặc file gốc đã sửa.

Khoảng dung lượng: 1 phút video ≈ 10–20 MB.

## 6. Tải lên Yandex

```bash
set -a; source ~/.phim-video.env; set +a      # nạp khóa S3 vào terminal hiện tại
npm run videos:upload -- ~/Phim/da-xu-ly --dry-run   # xem trước, chưa tải gì
npm run videos:upload -- ~/Phim/da-xu-ly
```

Script làm những việc sau:
- tải `ep-NNN.mp4` lên `phim-video/videos/<tên-phim-không-dấu>/ep-NNN.mp4`. Tên tiếng Nga được đổi sang
  chữ Latinh, ví dụ «Тайная жена миллиардера» → `taynaya-zhena-milliardera`;
- tải ảnh bìa và poster lên `phim-covers/covers/<tên-phim>/...`;
- bỏ qua file đã có trên bucket với nội dung giống hệt, nên mạng rớt thì cứ chạy lại;
- ghi `~/Phim/da-xu-ly/episodes-upload.csv` với các cột `drama_title, episode_number, video_path,
  cover_url, duration_seconds` (thời lượng đo bằng ffprobe);
- in link poster của từng phim để dán vào cột `cover_url` của `dramas.csv`.

Nếu một video đã có trên bucket bị thay bằng bản khác, cuối cùng script in lệnh
`yc cdn cache purge ...`. Chạy lệnh đó, thay `<id_CDN>` bằng ID tài nguyên CDN, để khán giả không còn nhận bản cũ.

## 7. Nhập vào database

1. Thêm phim vào `dramas.csv` (mẫu: `backend/import-templates/dramas.csv`), dán link poster vào `cover_url`.
2. Nhập phim trước, rồi nhập tập:

```bash
SUPABASE_URL=https://api.example.ru SUPABASE_SERVICE_ROLE_KEY=... \
  npm run import -- --dramas ~/Phim/dramas.csv --episodes ~/Phim/da-xu-ly/episodes-upload.csv
```

Trong file tập, mỗi dòng cần `video_path` (video trên bucket, server tự ký link) **hoặc** `video_url`
(link `.mp4`/`.m3u8` công khai ở nơi khác). Mẫu: `backend/import-templates/episodes.csv`.
`video_path` chỉ được chứa chữ Latinh, số, `.`, `_`, `-` và `/`. Script tải lên luôn tạo đúng dạng này.
Nhập lại cùng một file không bị trùng: tập được nhận theo (phim, số tập).

## 8. Kiểm tra

1. Trong SQL Editor của Supabase (tài khoản quản trị), lấy một link đã ký:

   ```sql
   select public._cdn_signed_url('videos/taynaya-zhena-milliardera/ep-001.mp4');
   ```

   Mở link trong trình duyệt: video phải chạy. Xóa phần `?md5=...` hoặc sửa một ký tự → **403**.
2. Tự tạo link bằng lệnh trong tài liệu Yandex (kết quả phải giống hệt link server tạo với cùng `expires`):

   ```bash
   EXPIRES=$(( $(date +%s) + 3600 ))
   FILEPATH=/videos/taynaya-zhena-milliardera/ep-001.mp4
   SECRET='khóa-bí-mật'
   TOKEN=$(echo -n $EXPIRES$FILEPATH' '$SECRET | openssl md5 -binary | openssl base64 | tr +/ -_ | tr -d =)
   curl -I "https://video.example.ru$FILEPATH?md5=$TOKEN&expires=$EXPIRES"    # HTTP/2 200
   ```
3. Trong app: tập miễn phí phát được. Tập đang khóa phải mở bằng xu hoặc VIP rồi mới phát.

## Lỗi thường gặp

| Hiện tượng | Nguyên nhân hay gặp |
|---|---|
| Mọi link đều 403 từ CDN | `cdn_secure_token` khác «Секретный ключ» của CDN; hoặc vừa đổi cài đặt CDN, chờ 15 phút; hoặc `cdn_base_url` sai tên miền |
| Link cũ đang xem bị 403 | Link đã quá `cdn_link_ttl_seconds`. App cần tải lại danh sách tập để lấy link mới |
| 403/404 dù link đúng, file có trong bucket | Chính sách bucket (bước 3) thiếu dải IP CDN mới, hãy chạy lại bước 3; hoặc «Заголовок Host» chưa đúng (bước 4.1) |
| Tải lên báo `AccessDenied` | Chính sách bucket thiếu quy tắc cho `video-uploader` (bước 3.2), hoặc sai khóa S3 |
| Tập mở khóa rồi mà không có link | Tập chỉ có `video_path` nhưng `cdn_base_url`/`cdn_secure_token` còn trống |
| `duration_seconds` trống | Chưa cài ffmpeg/ffprobe (`brew install ffmpeg`) |
| Đổi khóa bí mật | Đổi ở CDN và `app_settings` cùng lúc, nên làm lúc ít người xem: CDN cần tới 15 phút để nhận khóa mới, trong lúc đó link mới có thể bị từ chối |

## Ghi chú kỹ thuật

- Chữ ký theo [tài liệu Yandex](https://yandex.cloud/ru/docs/cdn/concepts/secure-tokens), không giới hạn IP:
  `md5 = base64url(MD5("<expires><đường dẫn> <khóa>"))` bỏ dấu `=`; link =
  `<cdn_base_url>/<video_path>?md5=<md5>&expires=<expires>`. Hàm `public._cdn_token` trong migration
  `20261024000100_cdn_signed_urls.sql` tự kiểm tra kết quả với lệnh OpenSSL của tài liệu khi chạy migration.
- `expires` được làm tròn lên mốc 10 phút, nên trong 10 phút app nhận lại đúng link cũ và bộ nhớ đệm
  video trên điện thoại vẫn dùng được. Link sống từ 6 giờ đến 6 giờ 10 phút.
- Khi làm website sau này, phát video từ CDN trên trang web cần bật thêm CORS cho tên miền website trong
  cài đặt CDN («HTTP-заголовки и методы»).


## CDN ảnh trên server hiện tại

Server DramaRU dùng `images.dramaru.com` với nguồn `dramaru-covers`, cache 1 ngày.
Cấu hình DNS/TLS và mã resource nằm trong [hướng dẫn server](../deploy/dramaru.com.md#cdn-ảnh-bìa).
Đặt `YC_COVERS_BASE_URL=https://images.dramaru.com` cho CLI và `deploy/functions.env`.
URL ảnh có `?v=`: MD5 cho script CLI, mã mới cho mỗi lần admin chuẩn bị tải ảnh.
CDN phải giữ tham số `v` trong cache key. Việc tải file lên S3 vẫn dùng endpoint và
chữ ký PUT cũ; chỉ link đọc ảnh được chuyển sang CDN.
