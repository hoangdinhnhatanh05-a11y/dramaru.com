# Prompt: Gợi ý phim cá nhân hóa (Bước 0 + Bước 1)

> Copy toàn bộ phần dưới đường kẻ và đưa cho AI agent code. Agent cần quyền đọc/ghi repo này.

---

Bạn là kỹ sư làm việc trong repo **DramaRU** (thư mục `/Volumes/MSI/phim ngắn AI`). Đây là app xem phim ngắn dọc cho người xem ở Nga:
- `app/`: Flutter (dựa trên BytePlus VideoOne, đã thay player bằng `video_player`). iOS làm trước.
- `backend/supabase/`: Supabase tự host. Mọi logic nằm trong hàm SQL `SECURITY DEFINER`, RLS bật trên mọi bảng.
- `web/`: website HTML/CSS/JS thuần, build bằng `web/build.mjs`.
- `docs/legal/ru/`: văn bản pháp lý tiếng Nga (bản nháp chờ luật sư duyệt).

## Mục tiêu

Hiện tại app **không cá nhân hóa**. Mọi người đều thấy cùng một thứ tự phim. Hãy xây dựng gợi ý cá nhân hóa theo công thức (chưa dùng ML), chạy hoàn toàn trong Postgres, không thêm hạ tầng mới.

## Hiện trạng (đọc kỹ trước khi sửa)

- Feed «Рекомендации»: `get_drama_feed(p_offset, p_page_size)` trong `backend/supabase/migrations/20261024001300_feed_no_adult.sql`. Feed sắp theo `sort_order`, rồi `created_at`. Không có phim 18+. Chỉ lấy phim có `free_episodes >= 1`. App gọi hàm này ở `app/lib/src/solutions/minidrama/service/feed_service.dart` và phân trang bằng offset.
- Trang chủ: `get_drama_catalog` (`20261024001500_hide_adult_by_default.sql`) gồm 3 tab:
  - `popular` thực chất sắp theo `sort_order` do admin đặt tay, **không phải** theo độ phổ biến;
  - `new` sắp theo `created_at`;
  - `top` sắp theo `play_count`.
  
  UI nằm ở `app/lib/src/pages/home_page.dart`. Ở đó có `_ContinueCard` (xem tiếp) và `_GenreSheet` (chọn thể loại).
- Cuối phim: `get_related_dramas` (`20261026000400_related_dramas.sql`) tính theo số tag trùng với phim vừa xem. Widget là `app/lib/src/widgets/drama_finished.dart`.
- Lịch sử: bảng `watch_history` có **1 dòng cho mỗi cặp (user, drama)** và bị ghi đè. Bảng này được ghi bởi `save_progress(p_drama_id, p_episode_number, p_position_seconds)`; app gọi mỗi 10 giây từ `drama_player.dart`, web gọi từ `web/src/assets/js/watch.js`. `get_continue_watching` đọc từ bảng này.
- `favorites` (Мой список) dùng `toggle_favorite` và `get_my_list`.
- `record_play(p_episode_id)` (`20261023000000_init.sql`, quyền thực thi được siết trong `20261025000100_security_hardening.sql`):
  - chỉ cộng `play_count` toàn cục, không gắn với user và không chống đếm trùng;
  - app gọi ngay khi lướt tới video (`player_controller.dart`, hàm `setCurVideoVidByIndex`), kể cả khi chỉ xem 1 giây;
  - bất kỳ tài khoản khách nào cũng có thể đẩy «Топ» lên.
- `like_count` có trong DB nhưng app không có nút like. Không dùng cột này.
- Tag là `text[]` chữ tự do, không chuẩn hóa.
- Cài đặt có thể chỉnh không cần deploy: bảng `public.app_settings` và hàm `public._setting(key)`.
- Đồng ý (152-ФЗ):
  - bảng `consents`, ghi qua `record_consent`;
  - `consent_type` hiện chỉ có `'pd_processing','terms','marketing','cookies'` (giới hạn bằng CHECK constraint của bảng và bằng phần kiểm tra trong hàm, xem `20261024001200_consent_withdrawal_always.sql`);
  - app xử lý ở `app/lib/src/service/consent_service.dart`.
- Văn bản pháp lý **đã có sẵn bản nháp** mô tả đúng tính năng này:
  - `docs/legal/ru/recommendation-rules.md`: Правила применения рекомендательных технологий theo 149-ФЗ điều 10.2-2;
  - `docs/legal/ru/consent.md`: mục 3 là cá nhân hóa, có quyền tắt «в настройках»;
  - `docs/legal/ru/privacy-policy.md`: mục 4.3.
  
  Theo luật, phần mô tả thuật toán phải **khớp chính xác với code**.

## Việc cần làm

### A. Backend: 1 migration mới `backend/supabase/migrations/20261102000100_personal_recommendations.sql` (tách thêm file nếu quá dài)

**A1. Thu thập dữ liệu**
- Bảng `episode_views`, khóa chính `(user_id, episode_id)`, gồm các cột:
  - `drama_id`, `max_position_seconds`, `completed`, `first_at`, `last_at`;
  - `last_play_counted_on date` (để chống đếm trùng).
  
  `completed` = true khi vị trí ≥ 90% `duration_seconds`, hoặc ≥ duration − 5 giây. Nếu không có `duration_seconds` thì để false.
- Bảng `feed_signals`, khóa chính `(user_id, drama_id)`, gồm các cột:
  - `shown_count`, `last_shown_at`;
  - `skip_count`, `last_skip_at`;
  - `open_count`, `last_open_at`.
  
  Chỉ lưu số tổng hợp, không lưu từng sự kiện, để kích thước bảng không tăng vô hạn.
- Bảng `user_genre_prefs (user_id, tag, created_at)`, khóa chính `(user_id, tag)`. Mỗi user tối đa 5 thể loại.
- Bảng `drama_daily_plays (drama_id, day, plays)`: lượt xem gộp theo ngày, không gắn với user. Dùng để tính độ hot 7 ngày.
- Mọi khóa ngoại có `on delete cascade` tới `auth.users` và `public.dramas`. Bật RLS, chỉ cho phép `select` dòng của chính mình. **Không** có policy cho phép ghi. Thêm index cho các truy vấn bên dưới.
- Sửa `save_progress` (giữ nguyên chữ ký để app/web cũ vẫn chạy):
  - vẫn ghi `watch_history` như cũ;
  - upsert thêm `episode_views`: lấy `max_position_seconds` lớn nhất và giới hạn ở `duration_seconds`;
  - bỏ qua nếu phim chưa publish hoặc tập không tồn tại.
- Sửa `record_play(p_episode_id)`:
  - chỉ cộng `episodes.play_count`, `dramas.play_count` và `drama_daily_plays` khi user này **chưa được đếm tập này trong hôm nay** (dựa trên `episode_views.last_play_counted_on`);
  - mỗi user tối đa 300 lượt được đếm mỗi ngày;
  - phim chưa publish → bỏ qua.
- RPC mới `record_feed_signals(p_events jsonb)`: mảng tối đa 50 phần tử dạng `{drama_id, kind}`, trong đó `kind ∈ ('shown','skip','open')`. Loại bỏ phần tử không hợp lệ, không báo lỗi. Khi user đã tắt gợi ý cá nhân thì **không ghi gì**.
- RPC `set_genre_prefs(p_tags text[])` và `get_genre_prefs()`:
  - tối đa 5 tag, mỗi tag tối đa 40 ký tự;
  - chỉ nhận tag đang tồn tại trong phim đã publish;
  - so sánh tag bằng `lower(btrim(tag))`.

**A2. Bật/tắt gợi ý cá nhân (theo `consent.md` mục 3)**
- Thêm `'recommendations'` vào CHECK constraint của `consents.consent_type` **và** vào phần kiểm tra trong `record_consent`.
- Tạo hàm nội bộ `_reco_enabled(uid)`. Mặc định là true, vì gợi ý cá nhân đã nằm trong đồng ý `pd_processing`. Trả về false nếu bản ghi `'recommendations'` mới nhất có `granted = false`.
- Khi user tắt (ghi `granted = false`): xóa ngay `feed_signals` và `user_genre_prefs` của user đó. Giữ lại `episode_views` và `watch_history`, vì chúng còn dùng cho «Продолжить просмотр» (mục đích 4.2 trong privacy policy).

**A3. Công thức chấm điểm** (đặt các trọng số trong `app_settings`, key `reco_weights`, kèm giá trị mặc định trong code)
- Mức độ thích từng tag của user: lấy tổng điểm trên các phim user đã tương tác, rồi nhân với hệ số giảm dần theo thời gian `0.5 ^ (số ngày kể từ lần tương tác cuối / 30)`. Điểm mỗi phim:

  | Hành động | Điểm |
  |---|---|
  | Xem hết phim (mọi tập đều `completed`, hoặc tập cuối `completed`) | +3 |
  | Có trong «Мой список» | +3 |
  | Có ≥ 3 tập `completed` | +2 |
  | Chỉ xem tập 1 ≥ 30 giây | +0.5 |
  | Mỗi lần `skip` trong feed | −1 (tổng tối đa −3) |
  | Thể loại chọn ở màn hình làm quen | +2 (không giảm theo thời gian) |

  So sánh tag theo `lower(btrim())`.
- Điểm của phim ứng viên = `0.50 × affinity + 0.25 × hot7d + 0.15 × freshness + 0.10 × random()`, trong đó:
  - `affinity`: tổng mức độ thích các tag của phim, chuẩn hóa về khoảng 0..1;
  - `hot7d`: lượt xem 7 ngày gần nhất từ `drama_daily_plays`, lấy log rồi chuẩn hóa về 0..1;
  - `freshness`: bằng 1 nếu phim thêm vào trong 7 ngày gần nhất, giảm tuyến tính về 0 khi phim được 60 ngày.
- Loại khỏi kết quả:
  - phim chưa publish;
  - phim 18+ (với feed thì loại luôn; ở chỗ khác thì theo `p_include_adult`, giống `get_drama_catalog`);
  - phim user đã xem hết;
  - phim user đang xem dở (đã có ở «Продолжить»);
  - phim bị `skip` ≥ 2 lần trong 14 ngày gần nhất.
- Phim nhiều mùa (`season_group`, `season_number`): mỗi bộ chỉ hiện **1 mùa**. Đó là mùa nhỏ nhất user chưa xem hết. Nếu user đã xem hết mùa N thì mùa N+1 được +1.0 điểm để lên đầu.
- Đa dạng: sau khi chấm điểm, sắp lại kết quả để không có 2 phim liền nhau có cùng tag chính (`tags[1]`). Cứ mỗi 5 vị trí, 1 vị trí dành cho phim nằm ngoài 3 tag user thích nhất.
- Người dùng mới hoặc ít dữ liệu: có < 2 phim đã tương tác và chưa chọn thể loại. Khi đó, hoặc khi gợi ý cá nhân bị tắt, dùng điểm chung cho mọi người: `0.6 × hot7d + 0.25 × freshness + 0.15 × (thứ tự sort_order chuẩn hóa)`, vẫn áp dụng bước đa dạng.
- Hiệu năng: với 1.000 phim và 10.000 dòng tương tác, mỗi lần gọi phải dưới khoảng 50 ms. Chạy `explain analyze` trong test để chứng minh.

**A4. RPC đọc dữ liệu**
- `get_personal_feed(p_exclude uuid[] default '{}', p_page_size int default 10)`:
  - trả về cùng định dạng với `get_drama_feed` (`drama_meta` + `video_meta` của tập 1);
  - `p_exclude` là danh sách phim app đã hiển thị trong phiên, tối đa 500 id;
  - **không bao giờ trả về rỗng** khi còn phim hợp lệ: nếu đã hết ứng viên thì nới dần điều kiện (cho lại phim đã `shown` nhưng không bị `skip`, rồi cho tất cả).
  
  Giữ lại `get_drama_feed` cũ để không làm hỏng các bản app đã build.
- `get_for_you(p_limit int default 20, p_include_adult boolean default false)`: trả về danh sách `_drama_meta` cho kệ «Для вас».
- `get_related_dramas`: giữ cách tính theo tag như cũ. Chỉ thêm một thay đổi: khi user đang đăng nhập và đang bật gợi ý cá nhân thì loại phim user đã xem hết.
- Chuẩn hóa tag:
  - migration chạy một lần `btrim`, gộp khoảng trắng thừa, bỏ tag trùng không phân biệt hoa/thường trong `dramas.tags`;
  - `admin_upsert_drama` cũng chuẩn hóa như vậy khi lưu.

**A5. Bảo mật (bắt buộc)**
- Mọi hàm: `security definer`, `set search_path = ''`. Lấy user bằng `public._require_user()` hoặc `auth.uid()`, **không bao giờ** nhận tham số `p_user_id`.
- `revoke all ... from public, anon`, chỉ `grant` cho `authenticated`. App luôn có JWT, kể cả tài khoản khách. Hàm nội bộ (`_reco_enabled`, hàm tính điểm) không cấp quyền cho ai.
- Giới hạn mọi input: độ dài mảng, `p_page_size` từ 1 đến 50, `kind` chỉ nhận giá trị trong whitelist, giới hạn các số.
- Không lộ dữ liệu của người khác. Chỉ trả về `_drama_meta`, không trả về số liệu riêng của user khác.

### B. App Flutter (`app/`)

1. **Feed**: `feed_service.dart` chuyển sang `get_personal_feed` với danh sách `p_exclude` là các phim đã tải trong phiên. Bỏ phân trang theo offset.
2. **Tín hiệu feed**: tạo service gom sự kiện và gửi qua `record_feed_signals` mỗi khoảng 10 giây, khi app vào nền, hoặc khi đủ 50 sự kiện. Lỗi mạng thì bỏ qua, không hiện lỗi cho người xem.
   - `shown`: phim đứng trong màn hình ≥ 1 giây.
   - `skip`: lướt đi trước khi xem tập 1 được 3 giây, và chưa `open`.
   - `open`: bấm vào bộ phim, sang tập 2, hoặc xem hết tập 1.
3. **Đếm lượt xem**: gọi `record_play` **sau khi video thực sự phát được 5 giây**, không gọi ngay khi lướt tới. Làm tương tự trong `web/src/assets/js/watch.js`.
4. **Trang chủ**:
   - thêm kệ ngang «Для вас» (dùng `get_for_you`) ở trang đầu, gần `_ContinueCard`;
   - ẩn kệ khi người xem đã tắt gợi ý cá nhân;
   - đổi tên tab `popular` thành «Выбор редакции» cho đúng với cách sắp xếp (theo `sort_order`);
   - tab «Топ» giữ nguyên.
5. **Màn hình làm quen** (hiện một lần cho mỗi tài khoản, sau màn đồng ý trong `start_gate.dart`):
   - tiêu đề «Что вам нравится?»;
   - các ô chọn thể loại lấy từ `get_drama_genres`, chọn tối đa 5;
   - nút «Пропустить»;
   - lưu bằng `set_genre_prefs`.
   
   Người xem sửa lại được trong trang hồ sơ hoặc cài đặt.
6. **Cài đặt**: thêm công tắc «Персональные рекомендации» kèm dòng giải thích ngắn.
   - Tắt/bật = `record_consent('recommendations', granted)`, dùng cơ chế hàng đợi giống `setMarketing`.
   - Khi tắt, feed và «Для вас» chuyển sang thứ tự chung.
7. **Thông báo bắt buộc** theo `recommendation-rules.md` mục 1.4–1.5: dòng «В Сервисе применяются рекомендательные технологии» có link tới `$siteUrl/doc/recommendations/`. Đặt ở tab «Рекомендации» (ví dụ một nút ⓘ nhỏ) và ở mục Документы trong hồ sơ.
8. Mọi chữ hiển thị **bằng tiếng Nga** và nằm trong `app/lib/src/localization/app_ru.arb`; sau đó tạo lại file localization. Dùng «ВИП», không dùng "VIP". Trên iOS không có chữ hay link nào về mua bán (app là reader app, chỉ cho ВИП).

### C. Web (`web/`)
- `watch.js`: gọi `record_play` sau 5 giây phát, như mục B3.
- Trang tài khoản (`account.html` và JS của nó): thêm công tắc «Персональные рекомендации», hoạt động giống app.
- Các mục trên web vẫn **không cá nhân hóa** (đúng với `recommendation-rules.md` mục 2.2). Không thay đổi phần này.

### D. Tài liệu
- Cập nhật `docs/legal/ru/recommendation-rules.md` các mục 2–6 cho **khớp đúng với code**:
  - danh sách các mục dùng gợi ý cá nhân: feed, «Для вас», phần loại phim đã xem hết trong «Похожие сериалы»;
  - tín hiệu được dùng, các trọng số, thời gian giảm dần 30 ngày, khoảng 7 ngày cho độ hot;
  - «Модели машинного обучения не применяются»;
  - tên công tắc trong cài đặt;
  - sửa mục 2.2 cho khớp với các tab mới «Выбор редакции», «Новинки», «Топ».
  
  Chỉ điền các chỗ `[ЗАПОЛНИТЬ: сверить с реализацией]` liên quan đến thuật toán. **Giữ nguyên** banner «ПРОЕКТ (ЧЕРНОВИК)» và các ghi chú `[ПРОВЕРИТЬ ЮРИСТУ]`. Kiểm tra mục 4.3 của `privacy-policy.md` và mục 3 của `consent.md` có khớp với danh sách dữ liệu thực tế không; nếu không khớp thì sửa. Không tự sửa số phiên bản tài liệu (`build.mjs` tự tính).
- Viết `docs/recommendations.md` (tiếng Việt) cho lập trình viên: các bảng, công thức, cách chỉnh `reco_weights` trong `app_settings`, cách thử trên máy local.

## Kiểm thử (bắt buộc, phải chạy và báo kết quả thật)

- Backend: viết `backend/tests/recommendations.sql` và `.mjs` theo mẫu `backend/tests/related-dramas.*` (chạy qua `docker exec supabase_db_phim-ngan-ai psql`, **chỉ DB local**). Thêm script `test:reco` vào `backend/package.json`. Test phải bao gồm:
  - người dùng mới nhận thứ tự chung;
  - user thích "Романтика" thì phim romance lên đầu;
  - phim đã xem hết hoặc đang xem dở bị loại;
  - xem hết mùa 1 thì mùa 2 lên đầu và mỗi bộ chỉ hiện 1 mùa;
  - bị `skip` 2 lần thì phim biến mất;
  - tắt gợi ý thì kết quả giống thứ tự chung và `feed_signals`/`user_genre_prefs` bị xóa;
  - `record_play` chỉ đếm 1 lần mỗi user mỗi tập mỗi ngày;
  - không có phim 18+ trong feed;
  - phân trang bằng `p_exclude` không lặp phim và không trả rỗng khi còn phim;
  - role `anon` không gọi được;
  - input quá giới hạn bị cắt hoặc từ chối;
  - `explain analyze` với dữ liệu giả 1.000 phim.
- Chạy lại các test backend hiện có liên quan (`npm run test:related`, `test:android`, `test:reader-return`, `test:notifications`).
- App: unit test cho service gom tín hiệu (logic skip/shown/open) và cho đếm lượt xem sau 5 giây; widget test cho màn làm quen và công tắc. Chạy `flutter test`. Cập nhật integration test `home_test.dart` nếu tên tab thay đổi.
- Web: `cd web && npm test`, rồi `npm run build`.

## Lưu ý môi trường máy Mac này

- Supabase local: `cd backend && npm run start`. Áp migration lên DB **local** (`supabase migration up`, hoặc `supabase db reset` nếu cần; lệnh này xóa dữ liệu local). **Không bao giờ** đụng DB thật hoặc DB từ xa.
- Xcode nằm ở ổ ngoài: thêm tiền tố `DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer` trước lệnh `flutter build` hoặc `xcrun`.
- `flutter analyze` bị crash vì đường dẫn có ký tự Unicode ("ngắn"). Cách làm: `rsync` thư mục `app/` (bỏ `ios/`, `android/`, `build/`) sang một thư mục tạm có đường dẫn ASCII rồi chạy analyze ở đó. `flutter test` và `flutter build` chạy được ngay trong repo.

## Phạm vi và cách làm việc

- **Ngoài phạm vi**: "người xem phim này cũng xem" (collaborative filtering), embedding/pgvector, hạ tầng A/B, thanh toán, coin. Không sửa code thanh toán T-Kassa/IAP.
- Tạo nhánh `feat/personal-recommendations` từ `main`. Commit theo từng phần (backend → app → web → docs), message rõ ràng. **Không push, không merge.**
- Viết code giống phong cách xung quanh: SQL có comment tiếng Việt như các migration cũ, Dart theo style hiện có.
- Có chỗ nào chưa rõ hoặc phải đổi thiết kế (ví dụ hiệu năng không đạt) thì ghi rõ lý do vào báo cáo cuối, không lặng lẽ bỏ qua.
- Báo cáo cuối gồm:
  - danh sách file đã đổi;
  - các migration;
  - kết quả **thực tế** của từng lệnh test (đạt/lỗi, kèm output lỗi);
  - các việc chưa làm hoặc chưa kiểm chứng được (ví dụ chưa chạy trên simulator).
