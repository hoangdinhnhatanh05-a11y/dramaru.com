# Gợi ý cá nhân hóa DramaRU

Migration gốc: `backend/supabase/migrations/20261102000100_personal_recommendations.sql`.
Sửa sau review: `backend/supabase/migrations/20261102000200_reco_review_fixes.sql`; không sửa migration đã áp dụng.
Chạy trong Postgres, không ML, không dịch vụ mới. App dùng JWT cả với tài khoản khách.
Web giữ danh sách chung, nhưng tiến độ xem web vẫn có thể phục vụ gợi ý trong app.

## Dữ liệu và quyền

| Bảng | Khóa / dữ liệu | Mục đích |
|---|---|---|
| `episode_views` | `(user_id, episode_id)`, drama, vị trí tối đa, completed, first/last_at, last_play_counted_on | Tiến độ từng tập, hoàn tất, chống cộng lại lượt xem |
| `feed_signals` | `(user_id, drama_id)`, tổng shown/skip/open, mốc gần nhất, `previous_skip_at`, `hidden_at` | Chỉ tổng hợp; hai mốc skip kiểm tra ≥2 lần trong `skip_window_days`, `hidden_at` lưu «Не интересно» |
| `reco_impressions` | `id`, `user_id`, `drama_id`, `surface`, `position`, `slot`, `request_id`, `algo`, `created_at` | Log hiển thị của `get_personal_feed` và `get_for_you` (chỉ tài khoản đã đăng ký + còn đồng ý); không cấp quyền đọc cho client |
| `user_genre_prefs` | `(user_id, tag)`, created_at | Tối đa 5 tag chuẩn hóa, mỗi tag ≤40 ký tự |
| `drama_daily_plays` | `(drama_id, day)` với ngày UTC, plays | Độ hot; không có user_id |
| `profiles.reco_onboarded_at` | Một timestamp trong hồ sơ | Chỉ hiện màn làm quen một lần cho mỗi tài khoản, kể cả bấm bỏ qua |
| `consents` | Thêm loại `recommendations` | Mặc định bật nếu chưa có bản ghi; bản ghi mới nhất quyết định |

RLS trên cả bốn bảng mới; authenticated chỉ đọc dòng của mình ở ba bảng có user_id,
không ghi trực tiếp. Bảng daily không có policy đọc công khai. FK user/phim/tập đều cascade.
Tất cả hàm mới SECURITY DEFINER, search_path rỗng; hàm nội bộ không cấp EXECUTE cho client.
RPC cá nhân chỉ authenticated. Giữ `get_drama_feed` cũ cho client cũ.

`save_progress` vẫn ghi watch_history, bổ sung max-progress theo tập, bỏ qua tập không có/phim nháp.
Cả save_progress và record_feed_view dùng chung hàm nội bộ `_upsert_episode_view(uid,episode,position)`.
`record_feed_view(p_drama_id,p_position_seconds)` chỉ ghi tập 1 vào episode_views, không thêm/cập nhật
watch_history. RPC chỉ authenticated, bỏ qua user không còn tồn tại/phim nháp/thiếu tập như save_progress.

`FeedProgressPolicy` phân loại mỗi lần xem phim trong feed bằng thời gian **thực phát**, không phải
vị trí video: `<5 giây` không ghi dù force; `5..<30 giây`, chưa open → record_feed_view;
đã open hoặc `>=30 giây` → save_progress (vẫn phải đạt 5 giây). Open gồm bấm phim/chọn tập/
hoàn tất tập 1. Các hằng số `feedViewMinimumPlayback`, `feedContinueMinimumPlayback` là 5 và 30 giây.
Gửi lần đầu đủ ngưỡng, rồi cách 10 giây thực phát; khi rời phim/background/dispose gửi thêm một lần,
nhưng force không vượt qua ngưỡng 5 giây. Chuyển sang save_progress được gửi ngay, không đợi chu kỳ.
Mỗi lần vào lại phim có policy và mốc thời gian riêng. Chỉ phim đã mở, xem feed ≥30 giây hoặc xem
trong player và đã có watch_history mới được coi là «đang xem dở». Preview ngắn không làm mất
ứng viên khỏi «Для вас» chỉ vì đã phát; các bộ lọc completed/skip vẫn áp dụng độc lập.
Vị trí bị chặn 0..min(duration, 86400), không có duration thì tối đa 86400. Completed khi
≥90% duration hoặc ≥duration−5, không có duration thì false. Completed đã có không mất khi tua lại.
`record_play` khóa theo user, chỉ đếm một lần/tập/ngày UTC, tối đa 300 lượt/user/ngày.
Client đợi 5 giây thực phát, trừ pause/buffering/seek và quy đổi tốc độ về thời gian thực.
Đây không phải chứng thực việc xem: client cũ hoặc bị sửa có thể gọi sớm; server bảo đảm dedup/cap,
không ngăn được việc tạo hàng loạt tài khoản khách.

Tắt gợi ý hoặc rút toàn bộ `pd_processing` dùng chung advisory lock với set_genre_prefs/record_feed_signals: xóa ngay signal/prefs
trên server, không thể chen ghi sau khi rút. Giữ lịch sử, danh sách, mốc onboarding và dedup
cho chức năng xem. Đồng ý lại pd_processing chỉ bật gợi ý nếu recommendations không còn tắt;
đồng ý lại recommendations cũng không vượt qua pd_processing đang false. Bật lại cho phép
dùng lại lịch sử/list; prefs và signals đã xóa không hồi phục. Mọi việc xóa nằm trong cùng
transaction ghi consent, trước cả nhánh trả về sớm khi rút lại lặp.

## Công thức

Điểm phim đã tương tác = tổng các điều kiện thỏa mãn:

- hoàn tất mọi tập hoặc tập cuối: +3;
- có trong favorites: +3;
- ≥3 tập completed: +2;
- chỉ có tiến độ ở tập 1, vị trí ≥30 giây: +0,5;
- có ít nhất một open trong feed: +1 một lần cho mỗi phim, không nhân open_count;
- mỗi skip −1, tối đa −3 trước khi cộng các điểm dương.

Nhân tổng với `power(0.5, days_since_last_interaction / 30)`. Lần tương tác cuối là
max(last progress, favorite created_at, last skip, last open). Chỉ shown không làm mới decay.
Cộng điểm vào từng tag của phim; tag được chọn trực tiếp +2 không decay.
Tag so sánh lower(btrim()). Migration/admin lưu tag bỏ khoảng trắng thừa và trùng khác hoa/thường,
giữ cách viết và thứ tự xuất hiện đầu tiên, nên tags[1] vẫn là tag chính.

Điểm cá nhân = `0.50*affinity + 0.20*cowatch + 0.25*hot7d + 0.15*freshness + 0.10*random()`.

- affinity: min-max tổng điểm tag trên toàn bộ ứng viên hợp lệ, trước lọc tiến độ/mùa;
  tổng bằng nhau thì dương →1, còn lại →0.
- hot7d: `ln(1+sum(plays))` trong ngày UTC hiện tại và 6 ngày trước, chia max của ứng viên;
  toàn bộ không có lượt xem →0.
- freshness: `clamp((60-age_days)/53, 0, 1)`.
- cowatch: `Σ điểm_phim_j · jaccard(j, ứng viên)` trên các phim có điểm dương, chia max của ứng viên
  (mục «Co-watch, đa dạng, khám phá»). Người chỉ chọn thể loại, chưa xem gì: 0 cho mọi phim.
- random: mỗi ứng viên/mỗi request, chỉ khi cá nhân hóa đủ dữ liệu.

Nếu <2 phim có tiến độ/tương tác (open/skip/favorite) và không chọn thể loại: dùng điểm chung
`0.60*hot7d + 0.25*freshness + 0.15*editorial`. Shown đơn thuần không tính là tương tác.
Editorial chuẩn hóa sort_order nhỏ →1, lớn →0; tất cả bằng nhau →1. Tắt gợi ý cũng dùng công thức
này và bỏ mọi lọc theo lịch sử/phản ứng, để cùng danh mục cho thứ tự chung giống người mới.
Điểm bằng nhau phân xử theo UUID. Khi còn bật nhưng thiếu dữ liệu, lọc lịch sử vẫn áp dụng.

Mỗi nhóm mùa lấy mùa nhỏ nhất chưa hoàn tất; khi toàn nhóm hoàn tất, chỉ feed fallback mới có
thể lấy mùa đầu. Khi bật gợi ý, mùa N+1 được +1 khi mùa N đã hoàn tất, kể cả chưa đủ 2 phim tương tác.
Sắp tham lam theo nhóm ứng viên rồi điểm, đa dạng mềm `điểm × max(0.3, 0.7^k)` (k = số lần tag chính
trong 5 vị trí trước) thay cho luật cứng «không trùng tag chính liền nhau»; vị trí 3, 8, 13… là suất
khám phá phim mới; vị trí chia hết cho 5 ưu tiên phim không có bất kỳ tag nào trong top3 yêu thích,
không có thì lấy điểm hiệu dụng cao nhất còn lại. Chi tiết ở mục «Co-watch, đa dạng, khám phá».

## RPC và nới điều kiện

- `get_personal_feed(p_exclude uuid[]='{}', p_page_size=10)`: 1..50 phần tử,
  tối đa 500 exclude; trả `{drama_meta, video_meta}` tập 1. Không phim 18+, nháp,
  thiếu tập 1 hoặc free_episodes<1 trong bất kỳ bước fallback nào.
- Thứ tự nhóm ứng viên: chưa shown và không bị lọc → đã shown nhưng chưa skip → phim bị
  lọc theo lịch sử/skip → phim trong p_exclude. Chỉ vào nhóm lịch sử/skip nếu không còn ứng viên
  thông thường; chỉ lặp exclude nếu không còn phim chưa tải. Không nhồi phim bị loại vào cuối
  một trang còn ứng viên tốt. Khi chỉ còn mùa đã tải trong một nhóm, không nhảy sang mùa kế tiếp.
- `get_for_you(p_limit=20,p_include_adult=false)`: `_drama_meta`, 1..50, không fallback
  phim hoàn tất/đang xem/skip ≥2 trong 14 ngày. UI ẩn kệ khi tắt; API lúc tắt vẫn trả thứ tự chung.
- `get_related_dramas(p_drama_id,p_limit=6,p_include_adult=false)`: RPC công khai (anon và
  authenticated), không cá nhân hóa (co-watch là số liệu tổng hợp, giống nhau cho mọi người).
  Web gọi đúng một lần, không tải toàn bộ catalog.
- `get_related_dramas_for_me(...)`: RPC authenticated cho app; loại phim hoàn tất khi gợi ý bật,
  lúc tắt trả giống RPC công khai. Hai RPC dùng chung `_related_dramas(...,p_exclude_finished)`;
  điểm `0.6·IDF thẻ trùng + 0.4·jaccard co-watch` → trend → play_count → published_at/id, bộ lọc tuổi/publish/tập và một mùa mỗi bộ,
  limit 1..12. Hàm nội bộ không cấp EXECUTE; kết quả chỉ metadata, không URL video.
- `record_feed_signals(p_events)`: chỉ xét 50 phần tử đầu; JSON sai dạng, UUID/kind/phim sai bỏ qua.
  Cộng tối đa int32. Flutter buffer 50, flush mỗi 10 giây và vào nền, lỗi mạng bỏ, không gửi lại
  sự kiện của tài khoản cũ. Shown ≥1 giây hiển thị; skip <3 giây thực phát và chưa open;
  open khi mở phim/chọn tập hoặc hoàn tất tập 1.
- `set_genre_prefs(text[])`: từ chối >5 hoặc tag>40; chỉ giữ tag tồn tại ở phim publish.
  Mảng rỗng cũng ghi mốc onboarding. Khi tắt, không ghi prefs.
- `get_genre_prefs()`: `{tags:[],onboarded:bool,enabled:bool}`.

Flutter giữ 500 ID tải gần nhất trong phiên; không phân trang offset. Khi server quay vòng,
client không thêm thẻ trùng vào danh sách đang có; kéo refresh để bắt đầu lượt mới. Màn làm quen
có cache theo tài khoản trên thiết bị: `reco.onboarded.<userId> = true` thì vào app ngay,
không gọi get_genre_prefs. Server trả onboarded=true thì ghi lại dấu này. Nếu chưa có dấu,
chỉ chờ RPC tối đa 3 giây; lỗi/timeout vào app và thử lại lần sau. Đổi tài khoản kiểm tra cache
riêng, không dùng kết quả chậm của tài khoản cũ. Khi offline vẫn bỏ qua được.
Công tắc app dùng hàng đợi consent có sẵn, thông báo khi offline; server chuyển chung sau khi
nhận được withdrawal. Khi mạng không dùng được không thể tải danh sách thứ tự mới.

## Danh sách chung

Migration: `20261203000100_ranking_foundation.sql`, `20261203000200_ranking_lists.sql`.
Ý tưởng lấy từ mã nguồn mở, cài bằng SQL: «hot» có giảm dần theo thời gian của Reddit/Hacker News,
cận dưới Wilson (`reddit _sorts.pyx`), TF-IDF cho thẻ, đếm người xem duy nhất theo ngày.

| Danh sách | Thứ tự | RPC |
|---|---|---|
| Популярные / Популярное (web), `trending` | `trend = Σ weighted_viewers_ngày · 0.5^(tuổi_ngày/3)`, 28 ngày | `get_drama_channel.trending`, `get_drama_catalog('trending')` |
| Топ / Топ-10, `top` | Wilson 80% của tỷ lệ người xem tiếp ≥3 tập (hoặc hết phim) trong 90 ngày; hòa → trend | `get_drama_channel.top`, `get_drama_catalog('top')` |
| Новинки, `new` | `published_at` (lần đăng đầu) | `get_drama_channel.new`, `get_drama_catalog('new')` |
| Выбор редакции (app), `popular` | `sort_order` | `get_drama_catalog('popular')` |
| Рекомендуем (web) | đăng nhập + bật gợi ý: điểm cá nhân, phần ngẫu nhiên cố định theo user + ngày UTC; còn lại: công thức chung | `get_recommended_catalog` |
| Chip thể loại | Σ trend của phim mang thẻ, rồi số phim; tối đa 200 | `get_drama_genres` |
| Phim liên quan | `0.6·Σ IDF thẻ trùng (ln(N/df)+0.1) + 0.4·jaccard co-watch`, mỗi phần chuẩn hóa theo max → trend → play_count → published_at | `get_related_dramas(_for_me)` |
| Tìm kiếm | khớp tên/thẻ, xếp theo trend | `search_dramas` |

- `drama_daily_plays.viewers`: người xem khác nhau của phim trong ngày UTC; `weighted_viewers`: như vậy
  nhưng khách (chưa xác nhận email) × `guest_weight`. `plays` vẫn đếm từng tập. Ngày trước migration lấy
  `viewers = weighted_viewers = plays`.
- Khách được đếm nhưng không có lịch sử: `episode_views` vẫn chỉ cho tài khoản (trigger `ACCOUNT_REQUIRED`).
  Khách chống đếm trùng bằng `guest_plays(user_id, day, episode_id, drama_id)`, xóa dấu ngày cũ ở lần đếm kế
  tiếp và khi tính lại bảng điểm; cùng giới hạn 300 tập/ngày.
- «Người xem thật» cho Top: tập 1 ≥ 30 giây hoặc hoàn tất một tập; liếc 10 giây không tính.
- `drama_rank_stats` giữ trend/top, tính lại khi RPC danh sách được gọi và bản cũ quá 10 phút
  (`_ensure_drama_rank_stats`, chỉ một request tính nhờ advisory lock). Có thể chạy tay
  `select public.refresh_drama_rank_stats();`.
- `dramas.published_at`: trigger ghi khi đăng lần đầu; ẩn rồi đăng lại giữ ngày cũ; phim nhập kèm
  ngày quá khứ giữ ngày đó. Nhãn «Новинка» và `fresh` trong công thức gợi ý dùng cột này.
- Hot trong công thức gợi ý (`hot7d`) giờ là `ln(1+Σ weighted_viewers 7 ngày)` thay cho số lượt tập.
- Tham số trong `app_settings.rank_weights`: `guest_weight` (0..1, mặc định 0.5), `trend_half_life_days` (3),
  `top_min_seconds` (30), `top_episodes` (3), `top_window_days` (90).
- Thẻ từ media-sync đi qua `_normalize_drama_tags` như admin.
- Văn bản luật mục 1, 2, 3, 4 và «Общие подборки» trong mục 5 mô tả đúng các quy tắc này.

## Co-watch, đa dạng, khám phá

Migration: `20261203000300_reco_cowatch_diversity.sql`. Ý tưởng: SAR của Microsoft `recommenders`
(co-occurrence + Jaccard), author-diversity của X (`twitter/the-algorithm`), bandit UCB1 (`mabwiser`).

- **Co-watch.** `drama_cowatch(a, b, cooc, jaccard)`: `cooc` = số người đã xem thật cả hai phim
  (tập 1 ≥30 giây hoặc hoàn tất một tập, phim đang publish) trong `cowatch_window_days` (180),
  `jaccard = cooc / (n_a + n_b − cooc)`. Chỉ người `_reco_enabled` (rút đồng ý → bị loại ở lần tính
  sau); cặp `cooc < cowatch_min` (3) bị bỏ. Bảng chỉ giữ cặp phim + số đếm, không có user_id, không
  cấp quyền cho anon/authenticated. `_ensure_drama_cowatch()` tính lại khi bản cũ quá 6 giờ (advisory
  lock như rank stats); máy chủ chạy `deploy/scripts/refresh-reco.sh` mỗi giờ (timer
  `dramaru-reco-refresh`, xem `deploy/README.md`) để request không phải chờ.
  Self-join theo user: chi phí ~ Σ(số phim mỗi người)²; nếu catalog/lượt xem lớn lên nhiều thì
  giới hạn số phim gần nhất mỗi người trong CTE `seen`.
- **Phim liên quan** dùng `related_tags` (0.6) và `related_cowatch` (0.4); phim mới chưa có cặp
  co-watch chỉ còn phần thẻ.
- **Hạng cowatch trong điểm cá nhân**: chỉ cộng từ phim có điểm dương (phim bị skip không kéo
  phim xem cùng lên), chuẩn hóa chia max. Trọng số `reco_weights.cowatch` (0.20) cộng thêm, không
  chia lại các trọng số cũ; thứ tự chỉ phụ thuộc chênh lệch điểm.
- **Đa dạng mềm** (`_reco_rank`): mỗi vị trí chọn max `điểm × max(diversity_floor, diversity_decay^k)`,
  k = số lần tag chính trong `diversity_window` vị trí trước; hòa thì k nhỏ hơn thắng (người mới,
  random=0 vẫn xen kẽ). Sở thích mạnh có thể lặp một thể loại 2 lần liền, lần thứ 3 bị giảm xuống
  dưới thể loại khác (test `catalog-ranking.sql` mục 7).
- **Khám phá phim mới** (`_reco_explore`): phim publish chưa quá `explore_days` (14) ngày.
  `n` = số người đã được hiện phim trong feed, `opens` = số người đã mở, `N` = Σn của các phim mới;
  `ucb = min(opens/n, 1) + sqrt(2·ln(N+1)/n)`, chưa ai thấy → 1e6. Vị trí `j % explore_every = 3`
  (mặc định 3, 8, 13…) lấy phim có ucb cao nhất trong nhóm ứng viên tốt nhất; không có thì xếp
  bình thường. Áp dụng cho feed và «Для вас»; `get_recommended_catalog` (web) xếp theo điểm thuần
  để offset phân trang ổn định.
- Khóa mới: `rank_weights` thêm `cowatch_min`, `cowatch_window_days`, `related_tags`, `related_cowatch`;
  `reco_weights` thêm `cowatch`, `diversity_decay`, `diversity_floor`, `diversity_window`,
  `explore_every` (0 = tắt khám phá), `explore_days`. Migration chỉ bổ sung khóa thiếu.
- Văn bản luật: mục 2 (hai nguồn tổng hợp mới), 4 (công thức), 5 (đa dạng, khám phá, phim liên
  quan), 6 (rút đồng ý); Политика конфиденциальности mục 1.

- **Phản hồi tiêu cực, tín hiệu sâu hơn và log hiển thị** (`20261208000100_reco_feedback_impressions.sql`, xem chi tiết đánh giá ở `docs/recommendations-research.md`):
  - **Biên cấu hình riêng cho `reco_weights`:** chuyển từ kẹp chung `0..10` sang biên riêng theo từng khoá (`explore_days`: `1..365`, `affinity_half_life_days`: `1..365`, `skip_window_days`: `1..90`, `hide_days`: `1..3650`, `abandon_days`: `1..3650`, `impression_retention_days`: `1..3650`, `random_every`: `0..100`, `outside_every`: `0..50`).
  - **«Не интересно» (`hide`):** `record_feed_signals` nhận thêm `kind = 'hide'`, ghi `feed_signals.hidden_at = now()` mà không đổi các bộ đếm. Trong `hide_days` (mặc định `180`), phim bị loại khỏi mọi danh sách dùng `_reco_candidates`, bị trừ `hide` (`3`) điểm thẻ và đóng góp âm vào hạng `cowatch` (chuẩn hoá theo `max(abs(cw))`). App hiện nút `Icons.not_interested` trên feed cho tài khoản đã đăng ký còn bật gợi ý.
  - **Phân rã skip & bỏ dở:** thay cờ `ever_skipped` vĩnh viễn bằng `recent_skip` (`last_skip_at` trong `skip_window_days`, mặc định `14` ngày); cờ `watching` từ `watch_history` chỉ loại khỏi «Для вас» khi `updated_at` trong `abandon_days` (mặc định `60` ngày).
  - **Tín hiệu tương tác và cold-start:** ngưỡng tập 1 chuẩn hoá theo độ dài `least(30, 0.5 * duration_seconds)`; bổ sung điểm `continued` (`+1` khi đã xem tập > 1) và `unlocked` (`+2` khi đã mở khoá tập trong `unlocks`). Chế độ cá nhân chỉ bật khi có chọn thể loại hoặc ≥ 2 phim có tương tác thật (`first_seconds >= 30`, `completed_count > 0`, yêu thích, mở khoá, hoặc `skip`/`open`/`hide`), tránh chuyển chế độ sớm sau 2 preview 5–6 giây.
  - **Sửa lỗi `explore_every`, tối ưu `_reco_explore`, slot ngẫu nhiên:** điều kiện khám phá đổi thành `j >= least(3, v_every) and (j - least(3, v_every)) % v_every = 0` nên `explore_every` = `1, 2, 3, 5` đều hoạt động. Thêm index `feed_signals_drama_idx(drama_id) include (shown_count, open_count)` và `materialize` `_reco_weights()` trong `_reco_explore()`. Bổ sung slot ngẫu nhiên đồng đều ở vị trí chia hết cho `random_every` (mặc định `20`, `slot = 'random'`) khi không trùng slot khám phá.
  - **Log hiển thị `reco_impressions`:** `get_personal_feed` và `get_for_you` ghi vị trí, bề mặt, `slot` (`rank`/`explore`/`random`/`outside`), `request_id` và `algo = 'reco-v3'` cho tài khoản đăng ký còn bật đồng ý (bỏ qua khách ẩn danh và người đã rút đồng ý). Trigger trên `consents` tự xoá `reco_impressions` khi rút `recommendations` hoặc `pd_processing`. `prune_reco_impressions()` (chỉ `service_role`, gọi từ `deploy/scripts/refresh-reco.sh`) dọn bản ghi cũ hơn `impression_retention_days` (mặc định `90` ngày).

## Chỉnh trọng số

Chỉ vận hành trên đúng DB đã được cho phép. Ví dụ local:

```sql
update public.app_settings
set value = value || '{"affinity":0.55,"random":0.05}'::jsonb
where key = 'reco_weights';
```

Khóa mặc định:

```json
{"affinity":0.50,"cowatch":0.20,"hot7d":0.25,"freshness":0.15,"random":0.10,
 "general_hot7d":0.60,"general_freshness":0.25,"general_editorial":0.15,
 "finished":3,"favorite":3,"three_completed":2,"first_episode":0.5,
 "continued":1,"unlocked":2,"skip":1,"open":1,"hide":3,"genre":2,"next_season":1,
 "diversity_decay":0.7,"diversity_floor":0.3,"diversity_window":5,
 "explore_every":5,"explore_days":14,"random_every":20,"outside_every":5,
 "affinity_half_life_days":30,"skip_window_days":14,"hide_days":180,
 "abandon_days":60,"impression_retention_days":90}
```

Migration review bổ sung `open:1`, migration `20261208000100` bổ sung 10 khoá mới và biên riêng cho từng khoá (giữ nguyên cấu hình đã chỉnh).
Điểm open, continued, unlocked và hide đều nhân phân rã theo `affinity_half_life_days` (mặc định 30 ngày).
Khóa thiếu/sai kiểu dùng mặc định; mỗi khoá bị chặn trong biên riêng của mình. Không tự chia lại tổng trọng số.
Khuyến nghị giữ tổng trọng số công thức ở 1. Cập nhật quy tắc pháp lý cùng lúc
với thay đổi trọng số, giữ banner dự thảo và chờ luật sư duyệt trước phát hành.

## Rủi ro còn lại

Dedup từng user/tập/ngày và cap 300 lượt/ngày không ngăn được một người tạo nhiều tài khoản
khách để đẩy «Топ» hoặc hot7d. `deploy/.env.example` vẫn giữ `RATE_LIMIT_ANONYMOUS_USERS=100`
(tài khoản khách mới/IP/giờ). Không hạ ngưỡng theo IP một cách máy móc: CGNAT của các nhà mạng
Nga khiến nhiều người dùng thật có chung một IP, nên có thể chặn nhầm người xem.

Admin có thể chạy `backend/supabase/snippets/reco-suspicious-new-accounts.sql` để rà soát tài khoản
mới tạo trong 24 giờ nhưng có ≥100 tập được đếm trong ngày UTC hiện tại. Truy vấn chỉ đọc,
trả ID tài khoản, thời điểm tạo, cờ khách và số tập/phim; ngưỡng/cửa sổ nằm trong CTE params.
Không tự khóa/xóa tài khoản và không kết luận gian lận từ một tín hiệu hoặc IP chung.
Do episode_views chỉ giữ ngày đếm gần nhất cho mỗi user/tập, truy vấn phục vụ rà soát trong ngày,
không thay thế sổ thống kê lịch sử theo user. Không thay đổi rate limit hay thêm thu thập IP.

`backend/supabase/snippets/reco-spikes.sql` (chỉ đọc) liệt kê phim có số người xem hôm nay vượt
trung bình + 4σ của 14 ngày trước (tối thiểu 20 người) để admin xem có ai đang thổi «Популярные».
Phim mới ra hoặc vừa được quảng bá cũng có thể vượt ngưỡng: đây là tín hiệu để xem, không tự xử lý.

## Chạy local

```sh
cd backend
npm run start
npx --no-install supabase migration up --local
npm run test:reco
npm run test:related
npm run test:ranking
npm run test:notifications
```

`test:reco` chỉ chạy docker exec trên `supabase_db_phim-ngan-ai`; fixtures trong transaction
rollback, không reset dữ liệu. Có EXPLAIN ANALYZE feed/kệ trên 1.000 phim thêm mới và
10.000 episode_views của cùng user (ngoài 11 phim fixture chức năng).

```sh
cd app
flutter gen-l10n
flutter test
cd ../web
npm test
npm run build
npm run serve
```

Để chạy `npm run test:android` cần emulator `dramaru_test`/`emulator-5554` và web local8080.
`DEVELOPER_DIR=/Volumes/MSI/Applications/Xcode.app/Contents/Developer npm run test:reader-return`
cần simulator iPhone18Pro đã boot. Hai script tự tạo/xóa tài khoản thử, không dùng thanh toán thật.
Sau integration test cần cài lại app bình thường nếu tiếp tục dùng simulator.

Đường dẫn Unicode khiến analyzer crash: rsync app sang `/tmp/dramaru-reco-analyze/`,
loại `ios/`, `android/`, `build/`, `.dart_tool/`; chạy `flutter pub get` rồi `flutter analyze` ở đó.
Xem `docs/recommendations-review-validation.md` cho kết quả sửa sau review.
`docs/recommendations-validation.md` ghi lại đợt triển khai trước review.
