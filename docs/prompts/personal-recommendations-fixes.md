# Prompt: Sửa sau review gợi ý cá nhân hóa

> Copy toàn bộ phần dưới đường kẻ và đưa cho AI agent code. Agent cần quyền đọc/ghi repo này.

---

Bạn là kỹ sư làm việc trong repo **DramaRU** (`/Volumes/MSI/phim ngắn AI`): app Flutter (`app/`), backend Supabase (`backend/supabase/`), website (`web/`). Nhánh `feat/personal-recommendations` đã có tính năng gợi ý cá nhân hóa. Đặc tả gốc nằm ở `docs/prompts/personal-recommendations.md`, tài liệu kỹ thuật ở `docs/recommendations.md`. Review đã phát hiện các lỗi bên dưới. Hãy sửa **trên chính nhánh này**.

Đọc trước:
- `backend/supabase/migrations/20261102000100_personal_recommendations.sql`
- `app/lib/src/solutions/minidrama/pages/feed.dart`
- `app/lib/src/pages/start_gate.dart`
- `web/src/assets/js/catalog-data.js`
- `docs/legal/ru/recommendation-rules.md`

**Không sửa** migration `20261102000100` (đã áp dụng trên DB local). Mọi thay đổi SQL đặt trong migration mới `backend/supabase/migrations/20261102000200_reco_review_fixes.sql`. Với hàm cần đổi, dùng `create or replace` và viết lại toàn bộ thân hàm.

## 1. [Quan trọng] Lướt qua phim ở feed đã bị tính là "đang xem dở"

**Lỗi:** trong `feed.dart`, `_track()` gọi `_saveFeedProgress(force: true)` cho phim trước đó mỗi khi người xem lướt sang phim khác. Khi `force` thì chỉ cần `position > 0`, không cần đủ 5 giây. Vì vậy **mọi phim đã bắt đầu phát rồi bị lướt qua** đều được ghi vào `watch_history` qua `save_progress`. Hậu quả:
- phim hiện trong «Продолжить просмотр»;
- `_reco_candidates` coi phim là `watching`: phim biến khỏi «Для вас» và bị đẩy xuống nhóm cuối của feed.

Đã kiểm chứng trên DB local: gọi `save_progress(phim, 1, 6)` thì phim không còn trong `get_for_you` và xuất hiện trong `get_continue_watching`.

**Cách sửa:** tách dữ liệu dùng cho gợi ý khỏi danh sách «Продолжить».
- **SQL:**
  - Tách phần upsert `episode_views` trong `save_progress` thành hàm nội bộ `_upsert_episode_view(uid, episode, position)`. Giữ nguyên cách giới hạn vị trí và cách tính `completed`.
  - Thêm RPC `record_feed_view(p_drama_id uuid, p_position_seconds int)`: chỉ ghi `episode_views` của **tập 1**, **không** ghi `watch_history`. Áp dụng cùng các điều kiện như `save_progress`: user phải tồn tại, phim đã publish, tập phải có.
  - Quyền: `revoke all ... from public, anon`, `grant execute` cho `authenticated`. Hàm nội bộ không cấp quyền cho ai.
  - `save_progress` vẫn giữ nguyên chữ ký và hành vi.
- **App:** tách quyết định vào một class thuần, ví dụ `FeedProgressPolicy` trong `app/lib/src/service/`, để viết unit test được.
  - Phát thật < 5 giây: không ghi gì, kể cả khi `force` (lướt đi, vào nền, dispose).
  - Từ 5 giây đến dưới 30 giây và chưa `open`: chỉ gọi `record_feed_view`, giãn cách 10 giây như hiện tại; gọi thêm một lần khi rời phim.
  - Đã `open` (bấm vào phim, sang tập 2, xem hết tập 1) **hoặc** phát thật ≥ 30 giây: gọi `save_progress` như hiện tại. Từ lúc này phim mới vào «Продолжить».
  - Đặt 5 giây và 30 giây thành hằng số có tên rõ ràng.
- **Tài liệu:** sửa `recommendation-rules.md` mục 4.1, 4.2 và 4.4 để định nghĩa chính xác «начатые сериалы»: đã mở phim từ feed, hoặc xem ≥ 30 giây trong feed, hoặc xem trong trình phát. Cập nhật `docs/recommendations.md` cho khớp.

## 2. [Quan trọng] Web «Похожие сериалы» tải toàn bộ danh mục

**Lỗi:** migration mới đã chặn role `anon` gọi `get_related_dramas`. Để web vẫn chạy, `loadRelated` trong `web/src/assets/js/catalog-data.js` bị viết lại thành vòng lặp gọi `get_drama_catalog` nhiều lần nối tiếp (mỗi lần 60 phim) cho tới hết danh mục, ở mỗi lần mở trang phim. Với 600 phim là khoảng 10 request nối tiếp, chậm và tốn tài nguyên DB.

**Cách sửa:**
- **SQL:**
  - Tạo hàm nội bộ `_related_dramas(p_drama_id, p_limit, p_include_adult, p_exclude_finished boolean)` chứa logic xếp hạng hiện có (số tag trùng → `play_count` → `created_at`, mỗi bộ chỉ 1 mùa, cùng các bộ lọc). Khi `p_exclude_finished` là true thì loại các phim user đã xem hết (dùng `_reco_history()`). Không cấp quyền cho ai.
  - `get_related_dramas(p_drama_id, p_limit, p_include_adult)`: **công khai, không cá nhân hóa**, gọi `_related_dramas(..., false)`. Cấp lại quyền như ban đầu: `revoke all from public`, `grant execute to anon, authenticated`.
  - RPC mới `get_related_dramas_for_me(p_drama_id uuid, p_limit int default 6, p_include_adult boolean default false)`: chỉ cấp cho `authenticated`. Gọi `_related_dramas(..., public._reco_enabled(auth.uid()))`.
- **App:** `app/lib/src/service/related_drama_service.dart` chuyển sang `get_related_dramas_for_me`.
- **Web:**
  - Đưa `loadRelated` về đúng **một** lần gọi `get_related_dramas`, giống bản trên `main` (xem bằng `git show main:web/src/assets/js/catalog-data.js`). Xóa comment sai.
  - Sửa `web/tests/watch.test.mjs`: hiện có assert khẳng định web **không** gọi `get_related_dramas` (khoảng dòng 263); đổi lại cho đúng.
- **Test backend:**
  - `backend/tests/related-dramas.sql`: bỏ đoạn kiểm tra "anon bị chặn" mà nhánh này thêm vào; thay bằng kiểm tra anon **gọi được** và nhận kết quả không cá nhân hóa.
  - Thêm test cho `get_related_dramas_for_me`:
    - anon bị chặn;
    - phim đã xem hết bị loại khi gợi ý cá nhân đang bật;
    - phim đó không bị loại khi đã tắt;
    - thứ tự còn lại giống `get_related_dramas`.

## 3. Rút toàn bộ đồng ý xử lý dữ liệu chưa dừng gợi ý cá nhân

**Lỗi:** `_reco_enabled(uid)` chỉ kiểm tra loại đồng ý `'recommendations'`. Khi người dùng rút toàn bộ đồng ý `pd_processing`, server vẫn coi gợi ý cá nhân là bật và không xóa `feed_signals`/`user_genre_prefs`. Trong khi đó, `consent.md` ghi rằng gợi ý cá nhân nằm trong đồng ý `pd_processing`.

**Cách sửa:**
- `_reco_enabled(uid)` trả về false khi bản ghi **mới nhất** của `'recommendations'` **hoặc** của `'pd_processing'` có `granted = false`. Nếu không có bản ghi nào thì vẫn là true như hiện tại.
- `record_consent`: khi `p_type in ('recommendations', 'pd_processing')` và `granted = false`, xóa `feed_signals` và `user_genre_prefs` của user, trong cùng khóa advisory đang dùng. Ngoài phần này, giữ nguyên toàn bộ logic của `record_consent`.
- Test SQL:
  - rút `pd_processing` thì `_reco_enabled` = false, dữ liệu gợi ý bị xóa, `record_feed_signals` không ghi;
  - đồng ý lại `pd_processing` thì bật lại, trừ khi `'recommendations'` vẫn đang tắt.
- Cập nhật `recommendation-rules.md` mục 6.1 (và `consent.md` nếu cần) cho khớp với hành vi mới. Giữ nguyên banner bản nháp và các ghi chú `[ПРОВЕРИТЬ ЮРИСТУ]`.

## 4. Màn chọn thể loại gọi server ở mỗi lần mở app

**Lỗi:** `_GenreGate` trong `start_gate.dart` luôn gọi `get_genre_prefs` (timeout 6 giây) trước khi vào app, kể cả khi máy đã lưu dấu `reco.onboarded.<userId>`. Mạng chậm thì màn chờ kéo dài ở mọi lần mở app.

**Cách sửa:**
- Nếu dấu lưu trên máy là true thì vào app ngay, không gọi RPC.
- Nếu server trả `onboarded: true` thì lưu dấu trên máy để lần sau khỏi gọi.
- Giảm timeout xuống 3 giây; lỗi hoặc hết thời gian thì vào app như hiện tại.
- Widget test: có dấu trên máy thì không gọi RPC; server trả `onboarded` thì lưu dấu.

## 5. Trọng số cho hành động "mở phim" trong feed

Hiện `open` được 0 điểm: chỉ được tính là có tương tác và làm mới mốc thời gian.
- Thêm khóa `"open": 1` vào giá trị mặc định của `_reco_weights()`.
- Trong `_reco_candidates`, cộng `w.open` **một lần** cho mỗi phim có `open_count > 0`, không nhân theo số lần mở. Điểm này cũng giảm dần theo thời gian giống các điểm khác.
- Cập nhật dòng `app_settings` có key `reco_weights`, chỉ khi dòng đó chưa có khóa `open`:
  `update ... set value = value || '{"open":1}' where key = 'reco_weights' and not (value ? 'open')`.
- Test: phim đã mở xếp cao hơn phim tương đương chưa mở. Cập nhật mục 4.3 của `recommendation-rules.md` và `docs/recommendations.md`.

## 6. Chỉ ghi tài liệu: «Топ» vẫn có thể bị đẩy ảo bằng nhiều tài khoản khách

Mỗi tài khoản khách đếm được tối đa 300 lượt/ngày. `deploy/.env.example` đặt `RATE_LIMIT_ANONYMOUS_USERS=100` (tạo tài khoản khách theo IP mỗi giờ). **Không** hạ con số này một cách máy móc, vì nhà mạng di động Nga dùng CGNAT: nhiều người dùng thật chung một IP. Chỉ cần:
- thêm mục "Rủi ro còn lại" vào `docs/recommendations.md`;
- thêm một truy vấn SQL cho admin trong `backend/supabase/snippets/` để tìm tài khoản đáng ngờ: tài khoản mới tạo nhưng có nhiều lượt xem được đếm trong ngày.

## Kiểm thử (bắt buộc, báo kết quả thật)

- Backend (chỉ DB local, container `supabase_db_phim-ngan-ai`):
  - áp migration mới;
  - chạy `npm run test:reco`, `test:related`, `test:android`, `test:reader-return`, `test:notifications`;
  - thêm test cho mục 1: `record_feed_view` không tạo `watch_history`, phim vẫn còn trong `get_for_you` và không có trong `get_continue_watching`; `save_progress` vẫn thêm vào «Продолжить».
- App: unit test cho `FeedProgressPolicy` gồm các trường hợp < 5 giây, 5–30 giây, ≥ 30 giây, `open`, và rời phim khi `force`. Chạy `flutter test` và `flutter analyze` (xem lưu ý bên dưới).
- Web: `cd web && npm test && npm run build`.
- Benchmark `explain analyze` trong `test:reco` vẫn dưới khoảng 50 ms.

## Lưu ý môi trường máy Mac này

- Supabase local: `cd backend && npm run start`. **Không bao giờ** đụng DB thật hoặc DB từ xa.
- Thêm `DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer` trước lệnh `flutter build` hoặc `xcrun`.
- `flutter analyze` bị crash vì đường dẫn có ký tự Unicode. Cách làm: `rsync` thư mục `app/` (bỏ `ios/`, `android/`, `build/`) sang một thư mục tạm có đường dẫn ASCII rồi chạy analyze ở đó. `flutter test` chạy được ngay trong repo.

## Cách làm việc

- Làm trên nhánh `feat/personal-recommendations`, mỗi mục 1 commit. **Không push, không merge.**
- Văn bản pháp lý phải mô tả **đúng với code** sau khi sửa (149-ФЗ điều 10.2-2). Giữ nguyên banner bản nháp.
- Mọi chữ hiển thị cho người dùng viết bằng tiếng Nga trong `app_ru.arb`. Viết code theo phong cách code xung quanh.
- Báo cáo cuối gồm:
  - các commit;
  - các file đã đổi;
  - output thực tế của từng lệnh test;
  - việc chưa làm hoặc chưa kiểm chứng được.
