# Nghiên cứu tối ưu tải video & tài nguyên cho luồng video ngắn DramaRU

Tài liệu tổng hợp các kỹ thuật công nghiệp giúp đạt trải nghiệm lướt video ngắn gần như tức thì (mục tiêu `< 200 ms` từ lúc dừng vuốt tới khung hình đầu tiên, không nháy màn hình đen, giữ bộ nhớ và băng thông ổn định), đối chiếu trực tiếp với 7 nút thắt thực tế đã kiểm toán trên kiến trúc DramaRU (`Flutter + Media3/AVPlayer + tự vận hành Supabase + Yandex Cloud CDN`) và chốt danh mục tối ưu triển khai đợt này cùng lộ trình tiếp theo.

---

## 1. Kỹ thuật tối ưu tải video/tài nguyên của các nền tảng lớn

### 1.1 TikTok / ByteDance

Hệ thống phát video ngắn của TikTok giải bài toán cốt lõi: người xem có thể vuốt qua video sau chỉ 1–3 giây, nên mọi chi phí tải thừa (waste bandwidth) và độ trễ khởi tạo bộ giải mã (decoder cold-start) đều nhân lên hàng trăm lần mỗi phiên.

- **First-GOP Preloading (~2 giây / ~800 KB vào RAM hoặc cache đĩa):** Thay vì tải trước cả tập video, client chỉ tải trước phần header (`moov` / init segment) và GOP đầu tiên (~1–2 giây, thường `500–800 KB`) của các video kế tiếp (`index + 1`, `index + 2`). Dung lượng nhỏ giúp hầu hết video kế tiếp sẵn sàng ngay trên mạng 4G trước khi ngón tay rời màn hình, trong khi vẫn giữ tỷ lệ lãng phí băng thông ở mức thấp.
- **Hardware Decoder / Player Pooling:** Bộ giải mã phần cứng (`MediaCodec` trên Android, `VideoToolbox` trên iOS) bị giới hạn số phiên đồng thời theo SoC (nhiều máy Android tầm trung chỉ ổn định ở 3–4 instance). Thay vì tạo mới/huỷ liên tục mỗi lần vuốt, nền tảng duy trì một pool nhỏ player trong cửa sổ trượt để tái sử dụng surface và decoder, giảm giật khung hình và tránh lỗi `MediaCodec.CodecException`.
- **Off-screen First-Frame Pre-rendering:** Video ở vị trí `index + 1` được chuẩn bị (`prepare`) và giải mã sẵn khung hình đầu tiên ra texture/surface ngoài màn hình (ở trạng thái paused). Khi người xem kéo `PageView`, khung hình đầu tiên hiện ra đồng thời với chuyển động cuộn, triệt tiêu hoàn toàn khung đen và độ trễ `prepare -> first frame`.
- **Persistent HTTP/2 & QUIC Sockets:** Duy trì connection pool bền vững tới edge CDN bằng HTTP/2 hoặc HTTP/3 (QUIC) với TLS session resumption, tránh trả chi phí TCP + TLS handshake lặp lại (`100–300 ms`) cho từng manifest và từng segment.
- **Thuật toán điều tiết preload theo xác suất xem & tối ưu hàng đợi:**
  - **APL (*Adaptive Preloading of Short Video with Lyapunov Optimization*):** Mô hình hoá việc quyết định tải trước (tải video nào, dung lượng bao nhiêu) như bài toán tối ưu hoá Lyapunov nhằm cân bằng trực tiếp giữa xác suất rebuffering, thời gian chờ khung hình đầu tiên và lượng dữ liệu bị bỏ phí khi người dùng vuốt sớm.
    - Tham khảo: [APL: Adaptive Preloading of Short Video with Lyapunov Optimization (arXiv:2003.07569)](https://arxiv.org/abs/2003.07569)
  - **PDAS (*Probability-Driven Adaptive Streaming for Short Video*):** Đề xuất tại *ACM MM Short Video Streaming Grand Challenge*, ước lượng phân phối xác suất thời lượng xem của từng video để điều chỉnh ngưỡng preload và chất lượng tải xuống theo tốc độ vuốt thực tế.
    - Tham khảo: [PDAS: Probability-Driven Adaptive Streaming for Short Video (ACM MM, DOI: 10.1145/3503161.3551579)](https://dl.acm.org/doi/10.1145/3503161.3551579)

### 1.2 Meta / Instagram Reels & AndroidX Media3

Hệ sinh thái AndroidX Media3 (được Meta/Instagram và Google đồng tối ưu cho nguồn cấp video dọc) chuẩn hoá các khối xây dựng ở tầng player:

- **`DefaultPreloadManager` + `CacheDataSource` / `SimpleCache` dùng chung + sẵn sàng hai chiều `index ± 1`:** Quản lý mức độ ưu tiên tải trước theo khoảng cách từ mục đang phát (`index`), giữ sẵn sàng hai chiều (`index - 1` cho thao tác vuốt ngược và `index + 1` cho vuốt xuôi). Mọi player dùng chung một `SimpleCache` trên đĩa với cache key đã chuẩn hoá (bỏ chữ ký tạm thời trên query string), nên các segment đã tải ở bước preload được tái sử dụng trực tiếp mà không gọi mạng lại.
  - Tham khảo: [AndroidX Media3 — Preloading media](https://developer.android.com/media/media3/exoplayer/preloading-data)
- **`HlsMediaSource.Factory.setAllowChunklessPreparation(true)`:** Cho phép HLS chuẩn bị thông tin track (video/audio) trực tiếp từ thẻ `#EXT-X-STREAM-INF` (`CODECS`, `RESOLUTION`, `AUDIO`) và `#EXT-X-MEDIA` trong `master.m3u8` mà không cần chờ tải và phân tích media chunk đầu tiên trước khi hoàn tất bước `prepare`. Nhờ đó rút ngắn rõ rệt thời gian khởi động HLS khi master playlist khai báo đầy đủ metadata.
  - Tham khảo: [AndroidX Media3 — HlsMediaSource.Factory.setAllowChunklessPreparation(boolean)](https://developer.android.com/reference/androidx/media3/exoplayer/hls/HlsMediaSource.Factory#setAllowChunklessPreparation(boolean))
- **`OkHttpDataSource` HTTP/2 Connection Pooling:** Thay `DefaultHttpDataSource` (vốn dựa trên `HttpURLConnection` HTTP/1.1) bằng `OkHttpDataSource` dùng chung một `OkHttpClient` với `ConnectionPool`. Các request song song tới `master.m3u8`, `video.m3u8`, `audio-<lang>.m3u8` và các HTTP Range trên `video.mp4` / `audio-<lang>.mp4` được ghép kênh (multiplex) trên cùng kết nối HTTP/2 đang mở, loại bỏ hàng đợi kết nối và TLS handshake lặp lại.
  - Tham khảo: [AndroidX Media3 — Network stacks (OkHttp)](https://developer.android.com/media/media3/exoplayer/network-stacks)

### 1.3 YouTube Shorts & BytePlus VePlayer

Các nền tảng phát luồng thương mại như YouTube Shorts và BytePlus VePlayer (tiền thân của bộ khung VideoOne mà DramaRU kế thừa) tập trung vào giảm độ trễ bắt đầu phát (TTFF) và kiểm soát chặt vòng đời tải theo thao tác vuốt:

- **Ngưỡng `bufferForPlaybackMs` thấp (200–500 ms):** Mặc định ExoPlayer chờ `2.500 ms` đệm trước khi bắt đầu phát (`DEFAULT_BUFFER_FOR_PLAYBACK_MS`). Với video ngắn có GOP ngắn, hạ ngưỡng bắt đầu phát xuống `200–500 ms` cho phép đẩy khung hình đầu ra màn hình ngay khi nhận xong segment đầu tiên mà không chờ gom nhiều giây dữ liệu.
- **GOP và HLS segment ngắn (1–2 giây):** Theo đặc tả Apple HLS (RFC 8216), mỗi segment độc lập (`#EXT-X-INDEPENDENT-SEGMENTS`) bắt đầu bằng IDR keyframe. Segment dài `6s` buộc player tải ít nhất 6 giây video + 6 giây audio trước khi phát hoặc đổi ngôn ngữ; rút xuống `2s` giảm ~3 lần lượng byte tối thiểu cần tải cho khung hình đầu tiên và giúp cơ chế giới hạn buffer standby hoạt động chính xác.
  - Tham khảo: [Apple HLS — RFC 8216 (HTTP Live Streaming)](https://datatracker.ietf.org/doc/html/rfc8216)
- **Scroll-aware Prefetching & huỷ ngay khi vuốt:** Chỉ đẩy băng thông cho video kế tiếp sau khi video hiện tại đã vào trạng thái ổn định; khi người dùng vuốt nhanh qua nhiều mục liên tiếp, huỷ lập tức các tác vụ prefetch/init đã lỗi thời ngoài cửa sổ `keep` để không tranh chấp băng thông với video đích.
- **First-frame Cover Release:** Chỉ ẩn ảnh bìa (`CoverImage`) sau khi tầng native xác nhận đã vẽ khung hình video đầu tiên (`first frame rendered`), không ẩn ngay khi `initialize()` vừa hoàn thành. Nhờ vậy chuyển cảnh từ ảnh bìa sang video liền mạch, không xuất hiện khoảnh khắc màn hình đen `0 ms`.
  - Tham khảo: [BytePlus VOD — Preload Strategy](https://docs.byteplus.com/en/docs/byteplus-vod/docs-preload-strategy)

---

## 2. Đối chiếu 7 nút thắt thực tế của DramaRU

Qua kiểm toán toàn bộ luồng dữ liệu từ `app/` đến `backend/` và `deploy/`, 7 nút thắt trực tiếp gây chậm mở video, giật chuyển cảnh và tốn băng thông đã được xác định:

| # | Nút thắt đã kiểm toán | Hiện trạng trong mã nguồn | Tác động thực tế tới TTFF / UX |
|---|---|---|---|
| **1** | **Chuỗi 7 hop không cache của `.m3u8`/`.vtt` + thiếu gzip** | Mỗi lần player xin `master.m3u8`, `video.m3u8`, `audio-<lang>.m3u8`, `sub-<lang>.vtt`, request đi đủ 7 chặng (`App → Nginx → Kong → Deno Edge hls → PostgREST → Postgres → phản hồi`) với `Cache-Control: private, no-store`, không có cache RAM trên Edge Function và `deploy/nginx/nginx.conf` thiếu MIME `.m3u8`/`.vtt` trong `gzip_types`. Ngoài ra `_video_meta()` gọi `_hls_url()` lặp lại cho `master.m3u8` và từng file phụ đề; `refreshVideo()` lại gọi nguyên `get_drama_list()` cho cả bộ phim. | Tăng 3–4 round-trip động tới Postgres cho mỗi tập phim; payload playlist/WebVTT không được nén; tái mở tập cũ vẫn phải đi xuyên DB dù chữ ký `exp`/`sig` chưa đổi trong khung 10 phút. |
| **2** | **HTTP/1.1 `HttpURLConnection` mặc định** | `video_player_android` dùng stack HTTP mặc định (HTTP/1.1) nên các request nối tiếp/song song tới `api.dramaru.com` (manifest) và `video.dramaru.com` (byte-range `video.mp4` + `audio.mp4`) không tận dụng được HTTP/2 multiplexing và connection pool dùng chung. | Phát sinh thêm chi phí thiết lập socket/TLS và giới hạn song song trên mạng di động độ trễ cao. |
| **3** | **Đổi track âm thanh sau `init()` do `master.m3u8` cố định `DEFAULT=YES` trên `ru`** | `public.hls_playlist()` luôn đặt `DEFAULT=YES` theo cờ tĩnh `t->>'default'` (thường là `ru`). Khi người xem chọn ngôn ngữ khác (ví dụ `en` hoặc `original`), player khởi tạo bằng `audio-ru.m3u8`, tải init + segment đầu tiếng Nga, rồi `VideoController._applyLanguage()` mới đổi track sang `en` sau khi `initialize()` xong. | Lãng phí toàn bộ dữ liệu audio tải ban đầu và cộng thêm 1 vòng gọi `audio-<lang>.m3u8` + 1 vòng tải CDN Range trước khi nghe đúng tiếng. |
| **4** | **`STANDBY_MAX_BUFFER_US = 6s` dễ bị vượt tới 2 segment (= 12s) với `-hls_time 6`** | `deploy/media-sync/sync.mjs` đóng gói HLS fMP4 với mặc định `MEDIA_SYNC_HLS_TIME = 6`. Vì Media3 chỉ dừng tải ở ranh giới segment, một player ở trạng thái standby (mục `index + 1`) thường kéo trọn 1–2 segment = `6–12s` video + audio trước khi `LoadControl` chặn được. | Tốn gấp 2–3 lần dung lượng tải trước cho video kế tiếp, tranh chấp băng thông với tập đang phát và làm chậm thời điểm nhận đủ segment đầu tiên. |
| **5** | **Độ trễ `100–250 ms` của `didRenderFrame` do polling** | Client xác nhận video đã bắt đầu phát khung hình bằng cơ chế thăm dò (`position > 0` / chu kỳ cập nhật progress) thay vì nhận sự kiện khung hình đầu trực tiếp từ player. | Ảnh bìa bị giữ lâu thêm `100–250 ms` (hoặc gỡ quá sớm gây lóe đen), tạo cảm giác video phản hồi chậm dù bộ giải mã đã xuất hình. |
| **6** | **Gọi trùng `get_my_consents` khi mở app** | Khởi động lạnh kích hoạt nhiều lời gọi trùng lặp `get_my_consents` qua PostgREST song song với lời gọi lấy cấu hình và danh sách feed đầu tiên. | Tăng độ trễ khởi động lạnh, chiếm băng thông/kết nối và tạo tải RPC thừa cho backend ngay giây đầu tiên mở app. |
| **7** | **Tạm dừng video bàn giao Feed → Series và chặn trên `get_drama_seasons`** | Khi người xem chuyển từ Feed sang trang xem trọn bộ (`DramaPlayerView`), luồng bàn giao mượn `VideoController` (`lend`/`adopt`) vẫn bị tạm dừng hoặc phải chờ gọi `get_drama_seasons` hoàn tất trước khi tiếp tục phát mượt. | Xuất hiện khựng hình/ngắt tiếng khó chịu đúng lúc người dùng đã quyết định xem tiếp bộ phim. |

---

## 3. Bảng tổng hợp các tối ưu triển khai đợt này

Mọi thay đổi đều tuân thủ nghiêm ngặt quy định sản phẩm của DramaRU: không thêm host nước ngoài/CDN bên thứ ba (**152-ФЗ**), không cache `.m3u8`/`.vtt` lên đĩa trên Android (chỉ cache RAM theo TTL có giới hạn), giữ nguyên quy tắc ẩn 18+ (`p_include_adult`) và chế độ Reader Mode trên iOS (**App Store 3.1.3(a)**).

| Lớp | Hạng mục triển khai | Cơ chế & tệp chính | Nút thắt giải quyết |
|---|---|---|---|
| **Backend / Deploy** | **Chọn sẵn ngôn ngữ âm thanh trong `master.m3u8` qua `?lang=`** | `backend/supabase/migrations/20261209000100_hls_fast_start.sql` (`public.hls_playlist(..., p_lang text default null)`) & `backend/supabase/functions/hls/index.ts`: đánh dấu `DEFAULT=YES` ngay cho ngôn ngữ người xem yêu cầu (tự fallback về track mặc định nếu tập không có ngôn ngữ đó). | Nút thắt #3 |
| **Backend / Deploy** | **Cache RAM có giới hạn trên Edge Function `hls` + `Cache-Control: private, max-age`** | `backend/supabase/functions/hls/index.ts`: LRU `Map` tối đa 256 mục theo `(episode, file, exp, sig, lang)` với TTL `min(exp - 5s, 60s)`, không cache lỗi/403; trả `Cache-Control: private, max-age=<ttl>` (tối đa 300s, chừa 30s trước `exp`) cho 200 OK. | Nút thắt #1 |
| **Backend / Deploy** | **Tối ưu `_video_meta()` & thêm RPC `refresh_episode_play_url()`** | `20261209000100_hls_fast_start.sql`: dùng CTE `materialized` `hls_ctx` tính `hls_base_url`, `expires`, `_hls_sig()` duy nhất 1 lần cho cả `play_url` và toàn bộ `subtitles[]`; thêm `public.refresh_episode_play_url(p_drama_id, p_episode_id)` để làm mới link 1 tập thay vì tải lại toàn bộ bộ phim. | Nút thắt #1 |
| **Backend / Deploy** | **Bật Gzip cho HLS playlist & WebVTT trên Nginx** | `deploy/nginx/nginx.conf`: bổ sung `application/vnd.apple.mpegurl`, `application/x-mpegurl`, `audio/mpegurl`, `text/vtt` vào `gzip_types`. | Nút thắt #1 |
| **Backend / Deploy** | **Rút mặc định độ dài segment HLS từ 6s xuống 2s** | `deploy/media-sync/sync.mjs`: đổi mặc định `MEDIA_SYNC_HLS_TIME` từ `6` sang `2` để giảm 3× dung lượng segment đầu và khớp chính xác với giới hạn buffer standby cho mọi tập đóng gói mới. | Nút thắt #4 |
| **Android Media3** | **HTTP/2 Connection Pooling với `OkHttpDataSource`** | Thay stack HTTP/1.1 mặc định trong `app/packages/video_player_android` bằng `OkHttpDataSource` dùng chung `OkHttpClient` (HTTP/2 + keep-alive pool) kết nối tới `api.dramaru.com` và `video.dramaru.com`. | Nút thắt #2 |
| **Android Media3** | **Chunkless HLS Preparation & tinh chỉnh `LoadControl` / RAM manifest cache** | Bật `HlsMediaSource.Factory.setAllowChunklessPreparation(true)`, giữ `DramaruCachePolicy.shouldCache() == false` cho `.m3u8`/`.vtt`/`/functions/v1/` (tuyệt đối không disk-cache playlist, chỉ cho phép cache RAM theo TTL ngắn), hạ ngưỡng `bufferForPlaybackMs` và đồng bộ `STANDBY_MAX_BUFFER_US` với segment 2s. | Nút thắt #1, #4 |
| **Android Media3** | **Tín hiệu khung hình đầu tiên (`onRenderedFirstFrame`) tức thì** | Chuyển tiếp sự kiện render khung hình đầu trực tiếp từ `ExoPlayer.Listener.onRenderedFirstFrame` về Flutter thay vì chờ polling progress. | Nút thắt #5 |
| **Flutter App** | **Gắn `?lang=` vào URL HLS & bỏ bước đổi track sau `init()`** | Truyền ngôn ngữ âm thanh hiện tại của `MediaLanguageService` vào query `?lang=` khi mở `master.m3u8`, giữ fallback chọn track nếu thiết bị/playlist không khớp. | Nút thắt #3 |
| **Flutter App** | **Gỡ `CoverImage` theo sự kiện khung hình đầu & dùng `refresh_episode_play_url`** | Lắng nghe sự kiện khung hình đầu để ẩn ảnh bìa mượt không lóe đen; gọi `refresh_episode_play_url` khi cần cấp lại link hết hạn cho một tập. | Nút thắt #1, #5 |
| **Flutter App** | **Khử gọi trùng `get_my_consents` & giữ mượt bàn giao Feed → Series** | Gộp/dedupe lời gọi `get_my_consents` lúc khởi động app; không tạm dừng `VideoController` đang bàn giao từ Feed sang Series và tải `get_drama_seasons` bất đồng bộ không chặn phát video. | Nút thắt #6, #7 |

---

## 4. Hạng mục lộ trình tiếp theo

Các hạng mục sau cần thay đổi sâu hơn ở tầng iOS native hoặc pipeline mã hoá lại kho video hiện có, nên được tách sang giai đoạn kế tiếp sau khi đo đạc thực tế đợt tối ưu này:

1. **iOS `video_player_avfoundation` Disk Cache & Buffer Tuning:**
   - Nghiên cứu vendor hoặc mở rộng mỏng `video_player_avfoundation` để đặt `AVPlayerItem.preferredForwardBufferDuration` thấp hơn cho player standby, kết hợp tầng cache segment fMP4 trên đĩa (qua `AVAssetResourceLoaderDelegate` hoặc local loopback proxy `127.0.0.1` trên máy, không đi qua bất kỳ máy chủ ngoài nào để bảo đảm 152-ФЗ) với cache key bỏ chữ ký `md5`/`expires`, tương đương `SimpleCache` trên Android.
   - Tuyệt đối không ghi đĩa `.m3u8`/`.vtt` có chữ ký ngắn hạn, bảo đảm cơ chế `ScreenCaptureProtection` và `IOS_READER_MODE=true` không bị ảnh hưởng.
2. **ABR Ladder (480p / 720p) cho HLS:**
   - Mở rộng `deploy/media-sync/sync.mjs` và `public.episode_media` / `public.hls_playlist()` để xuất 2 mức chất lượng video (`480p` ~`800–1.000 kbps` để khởi động cực nhanh trên 3G/4G yếu + `720p` ~`1.800–2.200 kbps` khi băng thông ổn định), dùng chung 1 nhóm track âm thanh `GROUP-ID="aud"`.
   - Khi có ABR ladder, player có thể bắt đầu ngay bằng segment 2s ở mức `480p` (~`200–250 KB`) rồi nâng lên `720p` ở segment tiếp theo, tiếp tục kéo giảm TTFF trên mạng di động chất lượng thấp.
