# Gợi ý cá nhân hóa DramaRU

Migration gốc: `backend/supabase/migrations/20261102000100_personal_recommendations.sql`.
Sửa sau review: `backend/supabase/migrations/20261102000200_reco_review_fixes.sql`; không sửa migration đã áp dụng.
Chạy trong Postgres, không ML, không dịch vụ mới. App dùng JWT cả với tài khoản khách.
Web giữ danh sách chung, nhưng tiến độ xem web vẫn có thể phục vụ gợi ý trong app.

## Dữ liệu và quyền

| Bảng | Khóa / dữ liệu | Mục đích |
|---|---|---|
| `episode_views` | `(user_id, episode_id)`, drama, vị trí tối đa, completed, first/last_at, last_play_counted_on | Tiến độ từng tập, hoàn tất, chống cộng lại lượt xem |
| `feed_signals` | `(user_id, drama_id)`, tổng shown/skip/open, mốc gần nhất, previous_skip_at | Chỉ tổng hợp; hai mốc skip đủ kiểm tra chính xác ≥2 lần trong 14 ngày |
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

Điểm cá nhân = `0.50*affinity + 0.25*hot7d + 0.15*freshness + 0.10*random()`.

- affinity: min-max tổng điểm tag trên toàn bộ ứng viên hợp lệ, trước lọc tiến độ/mùa;
  tổng bằng nhau thì dương →1, còn lại →0.
- hot7d: `ln(1+sum(plays))` trong ngày UTC hiện tại và 6 ngày trước, chia max của ứng viên;
  toàn bộ không có lượt xem →0.
- freshness: `clamp((60-age_days)/53, 0, 1)`.
- random: mỗi ứng viên/mỗi request, chỉ khi cá nhân hóa đủ dữ liệu.

Nếu <2 phim có tiến độ/tương tác (open/skip/favorite) và không chọn thể loại: dùng điểm chung
`0.60*hot7d + 0.25*freshness + 0.15*editorial`. Shown đơn thuần không tính là tương tác.
Editorial chuẩn hóa sort_order nhỏ →1, lớn →0; tất cả bằng nhau →1. Tắt gợi ý cũng dùng công thức
này và bỏ mọi lọc theo lịch sử/phản ứng, để cùng danh mục cho thứ tự chung giống người mới.
Điểm bằng nhau phân xử theo UUID. Khi còn bật nhưng thiếu dữ liệu, lọc lịch sử vẫn áp dụng.

Mỗi nhóm mùa lấy mùa nhỏ nhất chưa hoàn tất; khi toàn nhóm hoàn tất, chỉ feed fallback mới có
thể lấy mùa đầu. Khi bật gợi ý, mùa N+1 được +1 khi mùa N đã hoàn tất, kể cả chưa đủ 2 phim tương tác.
Sắp tham lam, tránh tag chính trùng liền nhau; vị trí chia hết cho 5 ưu tiên phim không có bất kỳ
tag nào trong top3 yêu thích. Nếu không có ứng viên phù hợp, tránh tag chính trước rồi lấy điểm
cao nhất còn lại. Danh mục nhỏ/thiếu thể loại không thể bảo đảm tuyệt đối cả hai điều kiện.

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
  authenticated), không cá nhân hóa. Web gọi đúng một lần, không tải toàn bộ catalog.
- `get_related_dramas_for_me(...)`: RPC authenticated cho app; loại phim hoàn tất khi gợi ý bật,
  lúc tắt trả giống RPC công khai. Hai RPC dùng chung `_related_dramas(...,p_exclude_finished)`;
  giữ điểm trùng tag → play_count → created_at/id, bộ lọc tuổi/publish/tập và một mùa mỗi bộ,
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

## Chỉnh trọng số

Chỉ vận hành trên đúng DB đã được cho phép. Ví dụ local:

```sql
update public.app_settings
set value = value || '{"affinity":0.55,"random":0.05}'::jsonb
where key = 'reco_weights';
```

Khóa mặc định:

```json
{"affinity":0.50,"hot7d":0.25,"freshness":0.15,"random":0.10,
 "general_hot7d":0.60,"general_freshness":0.25,"general_editorial":0.15,
 "finished":3,"favorite":3,"three_completed":2,"first_episode":0.5,
 "skip":1,"open":1,"genre":2,"next_season":1}
```

Migration review chỉ bổ sung `open:1` nếu reco_weights chưa có khóa open; giữ nguyên cấu hình đã chỉnh.
Điểm open cũng nhân decay 30 ngày như các điểm hành vi khác.
Khóa thiếu/sai kiểu dùng mặc định; số bị chặn 0..10. Không tự chia lại tổng trọng số.
Khuyến nghị giữ tổng trọng số công thức ở 1. Chu kỳ 30 ngày, hot7d, cửa sổ skip14 và các
ngưỡng xem là cố định trong SQL, không phải key config. Cập nhật quy tắc pháp lý cùng lúc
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

## Chạy local

```sh
cd backend
npm run start
npx --no-install supabase migration up --local
npm run test:reco
npm run test:related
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
