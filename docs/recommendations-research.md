# Nghiên cứu hệ thống đề xuất video và đánh giá hiện trạng DramaRU

## 1. Mục đích và phương pháp thu thập nguồn

Tài liệu này tổng hợp kiến trúc hệ thống đề xuất video của các nền tảng lớn cùng các thuật toán nền tảng phù hợp với đội ngũ nhỏ (Postgres/Supabase, vài nghìn đầu phim, chưa có hạ tầng ML riêng), đối chiếu với hệ thống đề xuất hiện tại của DramaRU và vạch lộ trình cải tiến.

**Phương pháp thu thập:**
- Thực hiện song song bằng hai agent nghiên cứu:
  1. **Recommender Codebase Auditor** (chỉ đọc): rà soát `docs/recommendations*.md`, toàn bộ migration SQL liên quan trong `backend/supabase/migrations/`, các test `backend/tests/*.sql` / `*.mjs`, phía Flutter (`app/lib/src/solutions/minidrama/`, `app/lib/src/service/feed_signal_service.dart`) và phía Web (`web/src/assets/js/`).
  2. **Recommender Literature Researcher**: tìm kiếm web các nguồn gốc (paper trên arXiv/Google Research/conference, engineering blog và trang minh bạch chính thức của các nền tảng).
- **Kiểm chứng URL:** mọi URL dưới đây đều lấy trực tiếp từ kết quả tìm kiếm web và được theo dõi redirect. Các DOI trực tiếp của ACM (`dl.acm.org`) trả về HTTP 403 với truy cập tự động nên được đánh dấu chưa kiểm chứng và luôn đi kèm một link thay thế đã kiểm tra (Google Research, ResearchGate, PDF gốc hoặc mirror). Phần mô tả tóm tắt nội dung từ trang paper và kết quả tìm kiếm (chưa đọc toàn văn từng bài báo).

---

## 2. Nguồn tham khảo

### 2.1. Các nền tảng video và mạng xã hội lớn

| Nguồn | Ý chính | Có thể học gì cho DramaRU |
|---|---|---|
| **YouTube — Deep Neural Networks for YouTube Recommendations** (Covington, Adams, Sargin, RecSys 2016). [Google Research](https://research.google/pubs/deep-neural-networks-for-youtube-recommendations/) · [PDF](https://research.google/pubs/archive/45530.pdf) *(ACM DOI 10.1145/2959100.2959190: chưa kiểm chứng)* | Kiến trúc hai tầng chuẩn ngành: tầng lấy ứng viên thu hẹp hàng triệu video xuống vài trăm bằng láng giềng gần nhất trên embedding lịch sử xem/tìm kiếm; tầng xếp hạng chấm điểm bằng hồi quy logistic có trọng số theo thời gian xem (dự đoán thời gian xem kỳ vọng thay vì click). Có đặc trưng «tuổi video» và «đã hiển thị bao nhiêu lần / gần đây bao lâu». | Giữ cấu trúc hai tầng (lọc ứng viên SQL rồi chấm điểm), ưu tiên thời gian xem/hoàn tất thay vì click, và giảm điểm phim đã hiện nhiều lần mà người xem không mở. |
| **YouTube — Recommending What Video to Watch Next: A Multitask Ranking System** (Zhao và cộng sự, RecSys 2019). [Google Research](https://research.google/pubs/recommending-what-video-to-watch-next-a-multitask-ranking-system/) · [PDF mirror](https://daiwk.github.io/assets/youtube-multitask.pdf) *(ACM DOI 10.1145/3298689.3346997: chưa kiểm chứng)* | Xếp hạng đa mục tiêu bằng Multi-gate Mixture-of-Experts (MMoE) cho cả tương tác (click, thời gian xem) và mức hài lòng (like, đánh giá). Dùng một nhánh nông (shallow tower) học **thiên lệch vị trí / lựa chọn** từ vị trí hiển thị lúc huấn luyện rồi bỏ khi phục vụ. | Tư duy đa mục tiêu (tổng trọng số của hoàn tất, xem tiếp tập sau, yêu thích trừ tín hiệu tiêu cực) và **bắt buộc ghi log vị trí hiển thị** để có thể khử thiên lệch vị trí sau này. |
| **YouTube — On YouTube's recommendation system** (Cristos Goodrow, blog chính thức 2021). [YouTube Blog](https://blog.youtube/inside-youtube/on-youtubes-recommendation-system/) · [How YouTube Works](https://www.youtube.com/intl/en_us/howyoutubeworks/recommendations/) | Tín hiệu tiến hoá từ click → watch time (2012) → «valued watch time» đo bằng khảo sát người dùng. Watch time không đồng nghĩa hài lòng, nên bổ sung khảo sát, like/dislike và «Not interested». | Không tối ưu mỗi click hay giây xem thô; bổ sung tín hiệu tiêu cực rõ ràng («Не интересно» / Không quan tâm) và tín hiệu hài lòng nhẹ. |
| **YouTube — Sampling-Bias-Corrected Neural Modeling for Large Corpus Item Recommendations** (Yi và cộng sự, RecSys 2019). [Google Research](https://research.google/pubs/sampling-bias-corrected-neural-modeling-for-large-corpus-item-recommendations/) | Mô hình two-tower retrieval dùng in-batch negatives kèm hiệu chỉnh độ phổ biến (`logQ`). | Bài học rẻ: luôn hiệu chỉnh thiên lệch độ phổ biến khi tính đồng xuất hiện hoặc độ tương đồng (IDF / chuẩn hoá). |
| **TikTok — How TikTok recommends videos #ForYou** (TikTok Newsroom, 2020). [Newsroom](https://newsroom.tiktok.com/en-us/how-tiktok-recommends-videos-for-you) · [Why a video is recommended](https://newsroom.tiktok.com/en-us/learn-why-a-video-is-recommended-for-you) | Xếp hạng dựa trên tương tác (xem hết video là tín hiệu rất mạnh, like, share, bình luận, follow), thông tin video (caption, âm thanh, hashtag), và thiết lập thiết bị/ngôn ngữ (trọng số thấp). Feed chủ động trộn nội dung đa dạng; «Not interested» hạ các video tương tự. | Đúng bộ tín hiệu cốt lõi cho feed phim ngắn: xem hết, xem lại, lướt bỏ nhanh, yêu thích, và «Не интересно» kèm trộn đa dạng. |
| **ByteDance — Monolith: Real Time Recommendation System With Collisionless Embedding Table** (Liu và cộng sự, 2022). [arXiv:2209.07663](https://arxiv.org/abs/2209.07663) | Hệ thống huấn luyện online với bảng embedding không va chạm, tự loại ID cũ/ít xuất hiện và đưa phản hồi mới vào mô hình trong vài phút. | Với video ngắn, độ tươi của phản hồi rất quan trọng: cập nhật phản hồi gần thời gian thực (flush ngay khi mở hoặc ẩn phim). Bản thân Monolith cần hạ tầng lớn. |
| **Netflix — The Netflix Recommender System: Algorithms, Business Value, and Innovation** (Gomez-Uribe & Hunt, ACM TMIS 2015). [ResearchGate](https://www.researchgate.net/publication/288873080_The_Netflix_Recommender_System_Algorithms_Business_Value_and_Innovation) · [PDF mirror](https://gwern.net/doc/reinforcement-learning/exploration/2015-gomezuribe.pdf) *(ACM DOI 10.1145/2843948: chưa kiểm chứng)* | Tổ hợp nhiều thuật toán chuyên biệt cho từng hàng trên màn hình (Continue Watching, Trending, Top-N, Because You Watched…). Thành công đo bằng retention và giá trị kinh doanh (~1 tỷ USD/năm) qua A/B test; chỉ số offline chỉ là bộ lọc sơ bộ. | Tổ chức màn hình thành các hàng/nguồn đơn giản, đánh giá theo retention, số tập xem tiếp và chuyển đổi mở khoá / ВИП thay vì chỉ đo độ chính xác offline. |
| **Netflix — Recommendations: Beyond the 5 stars (Part 1)** (Amatriain & Basilico, Netflix Tech Blog 2012). [Netflix Tech Blog](https://netflixtechblog.com/netflix-recommendations-beyond-the-5-stars-part-1-55838468f429) | Sau Netflix Prize, dự đoán điểm sao (RMSE) kém quan trọng hơn xếp hạng dựa trên hành vi ngầm (xem, hoàn tất), độ phổ biến, đa dạng và ngữ cảnh; A/B test là thước đo cuối cùng. | Ưu tiên phản hồi ngầm (xem, hoàn tất, mở khoá) và phối hợp độ phổ biến với cá nhân hoá làm baseline vững. |
| **Netflix — Artwork Personalization at Netflix** (Chandrashekar và cộng sự, Netflix Tech Blog 2017). [Netflix Tech Blog](https://netflixtechblog.com/artwork-personalization-c589f074ad76) | Dùng contextual bandit chọn ảnh bìa phù hợp từng người, cân bằng khám phá ảnh mới và khai thác ảnh hiệu quả nhất. | Có thể chạy Thompson sampling hoặc ε-greedy trên 2–4 poster / cảnh mở đầu mỗi phim ngay trong Postgres. |
| **Kuaishou — Deconfounding Duration Bias in Watch-time Prediction (D2Q)** (Zhan và cộng sự, KDD 2022). [arXiv:2206.06003](https://arxiv.org/abs/2206.06003) · [Bài tiếp theo 2024](https://arxiv.org/abs/2406.07932) | Thời gian xem thô thiên vị video dài và vòng lặp phản hồi khuếch đại thiên lệch này. D2Q chia nhóm độ dài và dự đoán phân vị thời gian xem trong cùng nhóm. | Phim ngắn có tập 1–3 phút khác nhau: chuẩn hoá theo tỷ lệ độ dài tập (`least(30, 0.5 * duration)` hoặc tỷ lệ hoàn tất) thay vì chỉ dùng giây thô. Làm được bằng SQL thuần. |
| **Kuaishou — TWIN: TWo-stage Interest Network** (Chang và cộng sự, KDD 2023). [arXiv:2302.02352](https://arxiv.org/abs/2302.02352) *(theo dõi thêm TWIN-V2 arXiv:2407.16357)* | Truy xuất nhanh các mục liên quan trong lịch sử dài hạn $10^4$–$10^5$ hành vi rồi chạy attention cùng một thước đo tương đồng. | Phiên bản nhẹ: tách sở thích ngắn hạn (trong phiên / gần đây) khỏi sở thích dài hạn có phân rã theo thời gian. |
| **Kuaishou — KuaiRand & KuaiRec** (Gao và cộng sự, CIKM 2022). [KuaiRand arXiv:2208.08696](https://arxiv.org/abs/2208.08696) · [kuairand.com](https://kuairand.com/) · [KuaiRec arXiv:2202.10842](https://arxiv.org/abs/2202.10842) | Chèn ngẫu nhiên video vào feed thật và log đủ loại phản hồi để tạo tập dữ liệu không thiên lệch phơi bày; KuaiRec chứng minh đánh giá trên log thưa dễ gây sai lệch thứ hạng thuật toán. | Dành một tỷ lệ nhỏ slot (2–5%, ví dụ 1/20 vị trí) chọn ngẫu nhiên đồng đều và ghi nhãn `slot='random'` trong impression log để phục vụ đánh giá không thiên lệch sau này. |
| **Meta — Scaling the Instagram Explore recommendations system** (Meta Engineering, 2023). [Meta Engineering](https://engineering.fb.com/2023/08/09/ml-applications/scaling-instagram-explore-recommendations-system/) · [Explore 2019](https://ai.meta.com/blog/powered-by-ai-instagrams-explore-recommender-system/) | Phễu nhiều tầng: retrieval (two-tower/ANN + nguồn heuristic) → early ranking → late ranking đa tác vụ → reranking theo luật nghiệp vụ và đa dạng. Điểm cuối là «công thức giá trị» có trọng số trên từng hành động dự đoán. | Học cấu trúc phễu và công thức tổng trọng số cấu hình được trong `app_settings` (`reco_weights`). |
| **Meta — AI System Cards & minh bạch xếp hạng** (2023). [System Cards](https://ai.meta.com/tools/system-cards/) · [Meta AI Blog](https://ai.meta.com/blog/how-ai-powers-experiences-facebook-instagram-system-cards/) · [About Meta](https://about.fb.com/news/2023/06/how-ai-ranks-content-on-facebook-and-instagram/) | Mô tả rõ ràng từng bước bằng ngôn ngữ phổ thông (thu thập ứng viên, lọc an toàn, dự đoán tương tác, kết hợp điểm, đa dạng hoá) cùng nút Interested / Not interested. | Mẫu tham khảo tốt cho cả nút «Не интересно» và trang công khai giải thích cơ chế gợi ý (đáp ứng yêu cầu minh bạch thuật toán tại Nga). |
| **Twitter/X — Recommendation Algorithm** (mã nguồn mở 2023). [GitHub the-algorithm](https://github.com/twitter/the-algorithm) · [InfoQ](https://www.infoq.com/news/2023/04/twitter-algorithm/) *(blog.twitter.com chuyển hướng blog.x.com trả 403: chưa kiểm chứng)* | Lấy ~1.500 ứng viên (in-network + out-of-network) → light ranker → heavy ranker đa mục tiêu (tín hiệu tiêu cực có trọng số âm rất lớn) → bộ lọc hiển thị, đa dạng tác giả, loại bài đã xem. | Bản thiết kế công khai rõ ràng nhất; tầng «ứng viên → chấm điểm → lọc & đa dạng → trộn» ánh xạ trực tiếp sang các hàm Postgres. |
| **Pinterest — Pixie** (Eksombatchai và cộng sự, WWW 2018). [arXiv:1711.07601](https://arxiv.org/abs/1711.07601) | Random walk có khởi động lại trên đồ thị pin–board trong bộ nhớ để gợi ý mục liên quan theo thời gian thực. | Với vài nghìn phim, đồ thị user ↔ phim rất nhỏ; đồng xem (`drama_cowatch`) tính trong SQL là đủ thay thế. |

### 2.2. Thuật toán nền tảng và công cụ phù hợp cho đội nhỏ

| Nguồn | Ý chính và cách áp dụng cho DramaRU |
|---|---|
| **Amazon.com Recommendations: Item-to-Item Collaborative Filtering** (Linden, Smith, York, IEEE Internet Computing 2003). [ResearchGate](https://www.researchgate.net/publication/308953917_Amazon_com_recommendations_Item-to-item_collaborative_filtering) | Tính sẵn bảng tương đồng item–item theo đồng tiêu thụ chạy định kỳ offline; lúc phục vụ chỉ tra cứu láng giềng. DramaRU **đã áp dụng** bằng `drama_cowatch` (Jaccard). |
| **Collaborative Filtering for Implicit Feedback Datasets** (Hu, Koren, Volinsky, ICDM 2008). [PDF](https://chrisvolinsky.com/files/publications/Collaborative_Filtering_for_Implicit_Feedback_Datasets.pdf) | Mô hình hoá hành vi ngầm thành sở thích nhị phân kèm độ tin cậy $c = 1 + \alpha r$, huấn luyện bằng ALS có trọng số. Là bước nâng cấp tự nhiên sau item-to-item CF (huấn luyện offline rồi lưu vector vào `pgvector`). |
| **A Contextual-Bandit Approach to Personalized News Article Recommendation (LinUCB)** (Li, Chu, Langford, Schapire, WWW 2010). [arXiv:1003.0146](https://arxiv.org/abs/1003.0146) | Contextual bandit cho nội dung mới và phương pháp đánh giá «replay» không thiên lệch từ log lưu lượng ngẫu nhiên. Là cơ sở cho khám phá phim mới (UCB1) và log slot ngẫu nhiên. |
| **Diversity reranking — MMR & YouTube DPP.** [MMR — Carbonell & Goldstein, SIGIR 1998 (PDF)](https://www.cs.cmu.edu/~jgc/publication/The_Use_MMR_Diversity_Based_LTMIR_1998.pdf) · [Webis index](https://ir.webis.de/anthology/publications/rec+conf+sigir+CarbonellG98) · [DPP tại YouTube — Wilhelm và cộng sự, CIKM 2018 (PDF)](https://jgillenw.com/cikm2018.pdf) | MMR chọn tham lam theo $\lambda \cdot \text{relevance} - (1-\lambda)\max\text{sim}$; DPP tối ưu đa dạng ở mức cả danh sách. DramaRU dùng phiên bản giảm mềm theo số lần lặp thẻ chính trong cửa sổ trượt (tương tự MMR). |
| **Unbiased Learning-to-Rank with Biased Feedback** (Joachims, Swaminathan, Schnabel, WSDM 2017). [arXiv:1608.04468](https://arxiv.org/abs/1608.04468) | Khử thiên lệch vị trí bằng Inverse Propensity Scoring (IPS). Điều kiện tiên quyết là phải log `position` và `surface` của mọi lần hiển thị. |
| **Đánh giá hệ thống đề xuất.** [On Sampled Metrics for Item Recommendation — Krichene & Rendle, KDD 2020](https://www.kdd.org/kdd2020/accepted-papers/view/on-sampled-metrics-for-item-recommendation.html) · [Trustworthy Online Controlled Experiments — Kohavi, Tang, Xu, Cambridge 2020](https://www.cambridge.org/core/books/trustworthy-online-controlled-experiments/D97B26382EB0EB2DC2019A7A7B518F59) | Chỉ số Recall/NDCG tính trên tập âm lấy mẫu dễ mâu thuẫn với toàn catalog — ở quy mô vài nghìn phim nên luôn đánh giá trên **toàn catalog**. Khi A/B test cần chỉ số mục tiêu chính (OEC) và các chỉ số guardrail (tỷ lệ bỏ qua, ẩn, chuyển đổi ВИП). |
| **pgvector & Supabase.** [pgvector GitHub](https://github.com/pgvector/pgvector) · [Supabase pgvector](https://supabase.com/docs/guides/database/extensions/pgvector) · [Semantic search](https://supabase.com/docs/guides/functions/examples/semantic-search) · [Automatic embeddings](https://supabase.com/docs/guides/ai/automatic-embeddings) | Lưu vector nội dung ngay trong Postgres. Lưu ý 152-ФЗ cấm gọi API nước ngoài lúc chạy: chỉ sinh embedding bằng model chạy nội bộ (ví dụ `gte-small` trong Edge Function hoặc batch job nội bộ). |

---

## 3. Hiện trạng hệ thống đề xuất của DramaRU (trước nâng cấp)

Toàn bộ logic gợi ý nằm trong Postgres SQL/plpgsql, chưa có ML hay dịch vụ tách riêng (xem `docs/recommendations.md`). Tham số kinh doanh nằm trong `app_settings` (`reco_weights` và `rank_weights`).

```text
APP (Flutter, đã đăng ký + đồng ý)           WEB (đã đăng nhập)
 feed exposure  ─► record_feed_signals ─┐     watch.js save_progress ─┐
 5–30s preview  ─► record_feed_view ────┤                             │
 ≥30s / open    ─► save_progress_at ────┼─► _upsert_episode_view ─► episode_views
 5s phát thật   ─► record_play ─────────┼─► record_play ─► drama_daily_plays (dedup 1/ngày, max 300/ngày)
 favorites / set_genre_prefs            └─► feed_signals (bộ đếm tổng), favorites, user_genre_prefs, watch_history

Batch mỗi giờ (deploy/scripts/refresh-reco.sh + _ensure_* fallback):
 refresh_drama_rank_stats ─► drama_rank_stats (trend, top)      [hạn 10 phút]
 refresh_drama_cowatch    ─► drama_cowatch (cooc, jaccard)      [hạn 6 giờ]

Phục vụ (RPC):
 _reco_candidates ─► _reco_rank (đa dạng mềm + UCB1) ─► get_personal_feed / get_for_you
 _reco_candidates(seeded)                            ─► get_recommended_catalog (web «Рекомендуем»)
 _general_scores                                     ─► get_drama_channel.recommend / web ẩn danh
 _related_dramas (0.6·IDF thẻ + 0.4·co-watch)        ─► get_related_dramas / get_related_dramas_for_me
```

**Cơ chế tính điểm tại thời điểm kiểm toán (`20261203000300_reco_cowatch_diversity.sql`):**
- **Lấy ứng viên:** không có tầng retrieval riêng; `_reco_candidates` chấm điểm mọi phim đã xuất bản có tập 1 (feed lọc thêm `free_episodes >= 1` và `age_rating < 18`), giữ 1 mùa chưa xem hết nhỏ nhất cho mỗi `season_group`.
- **Điểm tương tác mỗi phim (`drama_points`):** xem hết `+3`, yêu thích `+3`, hoàn tất ≥ 3 tập `+2`, xem tập 1 ≥ 30 s chưa xem tập sau `+0.5`, mở phim `+1`, trừ `min(skip_count, 3) × 1`, nhân phân rã bán rã 30 ngày (`0.5^(days/30)`).
- **Công thức cá nhân:** `0.50·a + 0.20·cw/max + 0.25·heat/max + 0.15·fresh + 0.10·rand + next_season_bonus`.
- **Công thức chung (khách / cold-start):** `0.60·hot + 0.25·fresh + 0.15·editorial + bonus` (hoàn toàn tất định).
- **Xếp lại (`_reco_rank`):** chọn tham lam theo `tier` (0: chưa thấy, 1: đã thấy chưa skip, 2: đã xem/đang xem/đã skip, 3: trong `p_exclude`) rồi theo `score × max(0.3, 0.7^k)` với `k` là số lần lặp `tags[1]` trong 5 vị trí trước. Vị trí `j % explore_every = least(3, explore_every)` (mặc định 3, 8, 13…) chọn phim mới ≤ 14 ngày có UCB1 cao nhất; vị trí `j % 5 = 0` ưu tiên phim ngoài top-3 thẻ.

**Các file chính liên quan:**
- SQL: `backend/supabase/migrations/20261102000100_personal_recommendations.sql`, `20261102000200_reco_review_fixes.sql`, `20261102000300_offline_progress_reco.sql`, `20261203000100_ranking_foundation.sql`, `20261203000200_ranking_lists.sql`, `20261203000300_reco_cowatch_diversity.sql`, `20261204000100_refresh_safeupdate.sql`.
- Client app: `app/lib/src/service/feed_signal_service.dart`, `app/lib/src/solutions/minidrama/pages/feed.dart`, `app/lib/src/solutions/minidrama/service/feed_service.dart`, `app/lib/src/service/playback_engagement.dart`.
- Client web: `web/src/assets/js/catalog-data.js`, `web/src/assets/js/watch.js`.

---

## 4. Đối chiếu với kiến trúc chuẩn ngành

| Thành phần chuẩn ngành | Hiện trạng DramaRU (trước nâng cấp) | Đánh giá |
|---|---|---|
| Nhiều nguồn ứng viên → xếp hạng → rerank | Có đủ logic, gộp trong một hàm SQL chấm toàn catalog | ✅ Đủ tốt ở quy mô vài nghìn phim |
| Log hiển thị (`impressions`) kèm vị trí, bề mặt, `request_id` | ❌ Chỉ có bộ đếm tổng `feed_signals.shown_count` theo cặp `(user, drama)` | 🔴 Thiếu nghiêm trọng |
| Tín hiệu xem hết, chuẩn hoá theo độ dài | Một phần: lưu `max_position_seconds` và `completed`, chưa chuẩn hoá ngưỡng tập 1 theo độ dài, chưa tính xem tiếp tập > 1 / mở khoá | 🟡 Trung bình |
| Tín hiệu tiêu cực rõ ràng («Не интересно») | ❌ Không có; nút «Скрыть» trên thẻ Tiếp tục xem chỉ ẩn cục bộ trên UI (`app/lib/src/home_page.dart:774-777`) | 🔴 Thiếu nghiêm trọng |
| Tín hiệu trong phiên gần thời gian thực | ❌ Đọc số liệu tổng, gửi lô mỗi 10 s | 🟡 Trung bình |
| Đa dạng hoá | ✅ Phạt mềm theo cửa sổ trượt + slot ngoài top-3 thẻ | ✅ Tốt |
| Khám phá & cold-start | ✅ Có UCB1 cho phim ≤ 14 ngày, nhưng phim long-tail cũ hơn không có slot ngẫu nhiên và có lỗi cấu hình `explore_every` | 🟡 Trung bình |
| Đặc trưng nội dung | Chỉ dùng mảng `tags`, chưa có embedding/mô tả | 🟡 Trung bình |
| Đánh giá offline và A/B | ❌ Không có khung đánh giá offline hay A/B | 🔴 Thiếu nghiêm trọng |

---

## 5. 10 điểm yếu và lỗi phát hiện (xếp theo mức ảnh hưởng)

1. **Không có impression log và không có vòng đánh giá:** chỉ lưu tổng `shown_count` cho feed (không có vị trí, bề mặt, `request_id`, phiên bản thuật toán). Không đo được CTR theo vị trí, thiên lệch vị trí hay so sánh A/B; trọng số chỉnh hoàn toàn thủ công (`docs/recommendations.md:198-224`).
2. **Chỉ tài khoản đã đăng ký và còn bật đồng ý mới được cá nhân hoá:** trigger chặn ghi dữ liệu khách (`20261103000100_registered_accounts.sql:27-31`) và client cổng hoá theo `account.isRegistered && consent` (`app/lib/src/solutions/minidrama/pages/feed.dart:60-61`). Khách và người mới thấy chung một thứ tự tất định (`backend/tests/recommendations.sql:72`), mỗi phiên feed mới lặp lại từ đầu (`feed_service.dart:33-38`).
3. **Tín hiệu tiêu cực yếu và phạt vĩnh viễn:** chưa có nút «Не интересно». Bỏ qua (`skip`) chỉ là lướt dưới 3 s, phạt tối đa −3 điểm suốt đời (`20261203000300:182`), và chỉ cần skip 1 lần duy nhất (`ever_skipped`) đã bị hạ xuống tier 2 vĩnh viễn không hết hạn (`20261203000300:245`). Phim từng có dòng `watch_history` bị loại vĩnh viễn khỏi «Для вас» kể cả khi đã bỏ dở nhiều tháng (`20261203000300:204,247`).
4. **Vòng lặp độ phổ biến:** `hot7d` chiếm 0.25 ở chế độ cá nhân và 0.60 ở chế độ chung; khám phá chỉ áp cho phim ≤ 14 ngày (`_reco_explore`, `20261203000300:263`), phim long-tail cũ hơn không có cơ hội khám phá.
5. **Lỗi cấu hình `explore_every`:** tại `20261203000300_reco_cowatch_diversity.sql:308`, điều kiện `j % v_every = least(3, v_every)` khiến khi `explore_every` là `1`, `2` hoặc `3`, `j % n` không bao giờ bằng `n` → **khám phá âm thầm tắt**.
6. **Thiếu index trên `feed_signals(drama_id)` và nguy cơ hiệu năng:** `feed_signals` chỉ có khoá chính `(user_id, drama_id)` (`20261102000100:26`), trong khi `_reco_explore` gom `feed_signals` theo `drama_id` ở **mỗi request** feed và «Для вас». Ngoài ra co-watch tự nối $O(\sum k^2)$ và `_ensure_*` có thể chạy ngay trong request người dùng nếu timer trễ (`20261203000300:97-104`).
7. **Chuyển chế độ cold-start đột ngột:** `_reco_history` đếm mọi `episode_views` có `max_position_seconds > 0` (`20261102000100:305`), nên chỉ cần 2 lần xem thử 5–6 giây là user chuyển sang chế độ cá nhân dù `drama_points` bằng 0 hết → mất điểm `editorial` và chuyển sang thứ tự kém ổn định.
8. **Tín hiệu tương tác còn nông:** không dùng mở khoá tập (`unlocks`), không tách tín hiệu xem tiếp tập > 1, không tính tỷ lệ độ dài tập 1, chưa có thời gian xem cộng dồn/xem lại.
9. **Chống gian lận yếu và cấu hình chết:** `record_play` tin vào client sau 5 s; `record_feed_signals` không giới hạn tốc độ gọi ngoài 50 sự kiện/lần; nhánh `guest_plays` / `guest_weight` thực tế không client nào chạm tới (`record_play` chỉ cấp cho `authenticated`, app chặn khách).
10. **Ràng buộc 18+ trên iOS dựa vào client** cho các RPC ngoài feed (feed đã ép `age_rating < 18` phía server), và các bảng tín hiệu chưa có cơ chế dọn dẹp theo thời hạn (`TTL`), đồng thời nhiều hằng số (30 ngày, 14 ngày, `j % 5`) bị hardcode trong SQL thay vì đưa vào `app_settings`.

---

## 6. Lộ trình cải tiến (P0 – P3)

| Ưu tiên | Hạng mục | Cơ sở tham khảo | Trạng thái |
|---|---|---|---|
| **P0** | Sửa lỗi `explore_every` (1, 2, 3, 5 hoạt động đúng). Thêm index `feed_signals(drama_id) include (shown_count, open_count)` và tối ưu `_reco_explore` (materialize `_reco_weights()` + Index-Only Scan). Đưa các hằng số hardcode (`affinity_half_life_days`, `skip_window_days`, `outside_every`, `hide_days`, `abandon_days`, `impression_retention_days`) vào `app_settings.reco_weights` với biên hợp lệ cho từng khoá. | — | ✅ Đã triển khai |
| **P0** | Tạo bảng `reco_impressions(user_id, drama_id, surface, position, slot, request_id, algo, created_at)` ghi từ `get_personal_feed` và `get_for_you`, có kiểm tra đồng ý, tự xoá khi rút đồng ý và hàm dọn định kỳ `prune_reco_impressions()`. | YouTube 2019, Joachims 2017 | ✅ Đã triển khai |
| **P1** | Thêm tín hiệu «Не интересно» (`hide` trên `feed_signals.hidden_at`, nút trên feed app): ẩn phim trong `hide_days`, giảm điểm thẻ và co-watch lân cận. Thay `ever_skipped` vĩnh viễn bằng `recent_skip` theo `skip_window_days` và giới hạn loại trừ phim bỏ dở bằng `abandon_days`. | YouTube 2021, TikTok | ✅ Đã triển khai |
| **P1** | Chuẩn hoá ngưỡng tập 1 theo độ dài (`least(30, 0.5 * duration)`), bổ sung điểm xem tiếp tập > 1 (`continued`) và mở khoá tập (`unlocked`), sửa lỗi chuyển chế độ cold-start sau 2 preview 5 s. | D2Q, Netflix | ✅ Đã triển khai |
| **P1** | Thêm slot ngẫu nhiên có log (`random_every`, mặc định 1/20, `slot='random'`) để khám phá phim long-tail và tạo dữ liệu không thiên lệch. | KuaiRand, LinUCB | ✅ Đã triển khai |
| **P2** | Khung A/B test theo hash `user_id` ghi `variant` vào impression; đa dạng hoá thứ tự cho khách theo seed; ghi impression cho catalog / related; đánh giá offline định kỳ trên toàn catalog. | Kohavi 2020, Krichene & Rendle 2020 | Chờ đợt sau |
| **P3** | Embedding nội dung bằng `pgvector` (model chạy nội bộ tuân thủ 152-ФЗ) và/hoặc Implicit ALS huấn luyện offline; giới hạn tốc độ `record_feed_signals` và siết kiểm tra 18+ phía server. | Hu 2008, pgvector | Chờ đợt sau |

---

## 7. Kết quả triển khai và đánh giá

### 7.1. Những gì đã triển khai (P0 + P1 thực tế)

- **Backend SQL** (`backend/supabase/migrations/20261208000100_reco_feedback_impressions.sql`, `deploy/scripts/refresh-reco.sh`):
  - `_reco_weights()` dùng bảng biên riêng `(key, default, lo, hi)` thay cho kẹp chung `0..10` (khắc phục luôn việc `explore_days = 14` từng bị kẹp về `10`), bổ sung 10 khoá mới (`hide`, `continued`, `unlocked`, `random_every`, `outside_every`, `affinity_half_life_days`, `skip_window_days`, `hide_days`, `abandon_days`, `impression_retention_days`).
  - Index phủ `feed_signals_drama_idx(drama_id) include (shown_count, open_count)` và tối ưu `_reco_explore()` (`with w as materialized (...)` + `count(*) filter (...)` để dùng Index-Only Scan).
  - Cột `feed_signals.hidden_at` và loại sự kiện `'hide'` trong `record_feed_signals`: ẩn phim trong `hide_days` trên mọi danh sách dùng `_reco_candidates`, trừ điểm thẻ và cho phép co-watch đóng góp âm (chuẩn hoá theo `max(abs(cw))`).
  - Thay `ever_skipped` vĩnh viễn bằng `recent_skip` theo `skip_window_days`; giới hạn loại trừ phim bỏ dở theo `abandon_days`.
  - Sửa ngưỡng tập 1 theo độ dài (`least(30, 0.5 * duration)`), thêm điểm `continued` (qua CTE `later_ep` tránh subquery tương quan) và `unlocked`, sửa lỗi chuyển chế độ cold-start sau 2 preview 5–6 s.
  - Sửa lỗi `explore_every` (`j >= v_off and (j - v_off) % v_every = 0`) và thêm slot ngẫu nhiên đồng đều (`random_every`, `slot = 'random'`).
  - Bảng `public.reco_impressions` (kèm trigger `registered_account_only`, trigger tự xoá khi rút đồng ý `recommendations`/`pd_processing`, và `prune_reco_impressions()` chạy trong `deploy/scripts/refresh-reco.sh`), ghi nhận tự động trong `get_personal_feed` và `get_for_you` (đã xác nhận mọi lời gọi client đều dùng POST).
- **Flutter app** (`feed_signal_service.dart`, `feed.dart`, `vertical_video_page.dart`, `app_ru.arb`, `app_localizations*.dart`):
  - Thêm nút «Не интересно» (`Key('feed-not-interested')`) trên feed cho tài khoản đã đăng ký còn bật đồng ý gợi ý; bấm nút sẽ phát `hide` một lần (chặn `skip`), flush ngay, hiện thông báo «Покажем меньше похожего» và chuyển sang phim kế tiếp.
- **Kiểm thử & mô phỏng** (`backend/tests/reco-feedback.sql`/`.mjs`, `backend/tests/reco-eval.sql`/`.mjs`, `app/test/recommendations_test.dart`):
  - Không phải sửa bất kỳ assertion nào của bộ test cũ (`test:reco`, `test:related`, 12 test `.sql` độc lập và `test:reco-feedback` đều PASS sau `npx supabase db reset`).
  - Lưu ý môi trường: `npm run test:ranking` chạy qua toàn bộ assertion nghiệp vụ (dòng 1–289) nhưng lỗi ở dòng cuối 292 (`load 'safeupdate';` → `ERROR: access to library "safeupdate" is not allowed`) trên ảnh `supabase/postgres:17.11.0.004` dưới quyền `-U postgres` **cả trước và sau** nâng cấp (lỗi môi trường có sẵn, không do thay đổi).
  - Flutter: `164/164` unit/widget test PASS, `flutter analyze --no-pub` không có cảnh báo mới ngoài `deprecated_member_use` cũ. Chưa thử trên điện thoại thật vì app trên máy trỏ tới production (chưa deploy migration nên server production sẽ bỏ qua `'hide'`).

### 7.2. Phương pháp mô phỏng offline và giới hạn

- **Mô phỏng (`npm run eval:reco`):** chạy trong một transaction `begin; … rollback;` trên local Docker DB (`vacuum analyze` trước mỗi lượt để tránh nhiễu dead tuples). Thế giới giả lập gồm `400` phim (`12` thể loại Nga, phân bố lệch, `10%` phim mới ≤ 14 ngày, `quality = random()^2`), `300` user đăng ký (`2` thể loại ưa thích, `30%` có onboarding), hàm `p_like(u, d)` và `likes`/`hides` tất định theo hash ID.
- **Quy trình:** warm-up `8` phim/user → `4` vòng `get_personal_feed(served, 10)` cho `120` user (refresh co-watch & rank stats sau mỗi vòng) → `session2` (`get_personal_feed('{}', 20)`) → `get_for_you(20)` → `seen_only` (loại toàn bộ phim chưa từng thấy để kiểm tra tỷ lệ phim đã ẩn xuất hiện lại khi cạn catalog) → bài đo độ trễ quy mô lớn (`+4.000` user, `+120.000` dòng `feed_signals`).
- **Giới hạn:** đây là người dùng giả lập với nhãn thích nhị phân tất định trên một catalog tổng hợp duy nhất — không thay thế được A/B test trên người dùng thật (retention, tỷ lệ xem tiếp tập sau, chuyển đổi ВИП).

### 7.3. Bảng so sánh A/B sạch (trước vs. sau)

Mỗi cấu hình chạy `2` lượt sau `npx supabase db reset` + `vacuum analyze`; cả Baseline (A1 == A2) và v3 (B1 == B2) đều khớp tuyệt đối trên mọi chỉ số phi độ trễ (`DETERMINISM: PASS`). Độ trễ là trung bình của 2 lượt.

| Chỉ số | Baseline (A) | v3 (`random_every=20`) | v3 (`random_every=0`) | Thay đổi (v3 vs. Base) |
|---|---:|---:|---:|---|
| `feed_precision` (4 vòng) | `0.3431` | **`0.3494`** | `0.3494` | **`+0.0063` (+1,8%)** |
| `feed_precision` theo vòng (R1 / R2 / R3 / R4) | `0.3375 / 0.3533 / 0.3392 / 0.3425` | `0.3375 / 0.3550 / 0.3625 / 0.3425` | giống v3 | R3 `+0.0233` |
| `feed_mean_p_like` | `0.3551` | `0.3536` | `0.3536` | `-0.0015` (trung tính) |
| `session2_precision` (`limit=20`) | `0.3471` | `0.3329` | `0.3300` | `-0.0142` (-4,1%) |
| `foryou_precision` (`limit=20`) | `0.3450` | `0.3433` | `0.3342` | `-0.0017` (trung tính) |
| `seen_only_precision` (cạn catalog) | `0.4642` | **`0.4979`** | `0.4883` | **`+0.0337` (+7,3%)** |
| `seen_only_hidden_count` (tỷ lệ) | **`203` (`8,46%`)** | **`0` (`0,00%`)** | **`0` (`0,00%`)** | **`-100%` (triệt tiêu)** |
| `ild` (số thể loại chính khác nhau / 10) | `7.6083` | `7.5250` | `7.5250` | `-0.0833` |
| `coverage` (phim khác nhau / 400) | `0.5225` | `0.5075` | `0.5075` | `-0.0150` |
| `longtail_share` (ngoài top 20% lượt xem) | `0.6281` | `0.6129` | `0.6129` | `-0.0152` |
| `fresh_share` (`age <= 14 ngày`) | `0.6510` | `0.6642` | `0.6642` | `+0.0132` |
| `feed_ms` p50 / p95 | `180.12 / 226.01 ms` | **`33.77 / 41.24 ms`** | `32.30 / 37.13 ms` | **`0.19×` (nhanh hơn 5,3×)** |
| `foryou_ms` p50 / p95 | `157.67 / 192.91 ms` | **`39.08 / 44.75 ms`** | `35.44 / 39.42 ms` | **`0.25×` (nhanh hơn 4,0×)** |
| `scale_feed_ms` (120k signals) p50 / p95 | `181.45 / 207.92 ms` | **`45.94 / 54.52 ms`** | `55.01 / 62.75 ms` | **`0.25×` (nhanh hơn 4,0×)** |
| `scale_foryou_ms` (120k signals) p50 / p95 | `181.36 / 216.49 ms` | **`46.08 / 51.02 ms`** | `54.89 / 64.97 ms` | **`0.25×` (nhanh hơn 3,9×)** |

**Nhận xét trung thực:**
1. **Cải thiện rõ nhất — hiệu năng và xử lý phim ẩn:**
   - Phát hiện điểm nghẽn thực sự trong `_reco_explore()` qua `EXPLAIN (ANALYZE, BUFFERS)`: bản gốc để Postgres inline `with w as (select public._reco_weights() w)`, khiến `_reco_weights()` bị gọi 400 lần mỗi request (`174,7 ms`, `30.241` buffer hits). Sau khi `materialize` CTE `w` và đổi sang `count(*) filter (...)` để tận dụng Index-Only Scan trên `feed_signals_drama_idx`, `_reco_explore()` giảm còn `2,25 ms` (nhanh hơn **78×**), kéo độ trễ toàn bộ `get_personal_feed` / `get_for_you` giảm **4–5×** cả ở chế độ thường lẫn ở quy mô `120k` `feed_signals` (và benchmark `1.000` phim trong `test:reco` giảm từ `461 ms` xuống `99 ms`) dù đã thêm ghi bảng `reco_impressions`.
   - Khi người dùng xem gần hết catalog (`seen_only`), phim đã bấm «Не интересно» giảm từ **`203` lần (`8,46%`) xuống `0`** và precision của lượt xem lại tăng `+7,3%` (`0.4642` → `0.4979`).
2. **Chất lượng xếp hạng trên mô phỏng tổng hợp gần như trung tính (hơi tích cực):**
   - `feed_precision` tăng nhẹ `+1,8%` (`0.3431` → `0.3494`), `foryou_precision` gần như giữ nguyên (`0.3450` → `0.3433`), trong khi `session2_precision` giảm nhẹ `-1,42 điểm %` (`0.3471` → `0.3329`) và `coverage` giảm nhẹ (`0.5225` → `0.5075`). Nguyên nhân chính: sửa kẹp biên giúp `explore_days = 14` hoạt động đúng (thay vì bị kẹp ở `10`), làm `fresh_share` tăng nhẹ (`0.6510` → `0.6642`), và trong thế giới giả lập phim mới có chất lượng trung bình thấp hơn phim đã nổi qua warm-up.
   - Ablation `random_every = 0`: giữ `random_every = 20` **không làm tụt precision** trên trang 20 mục (`session2`: `0.3329` vs `0.3300`; `foryou`: `0.3433` vs `0.3342`; `seen_only`: `0.4979` vs `0.4883`), nên có thể giữ mặc định `20` để thu thập log ngẫu nhiên không thiên lệch (KuaiRand/LinUCB).

### 7.4. Phần còn lại (P2 / P3 và quy trình lên production)

- **P2 / P3:** khung A/B theo hash `user_id` ghi `variant` vào `reco_impressions`; đa dạng hoá thứ tự cho khách theo seed phiên; ghi impression cho catalog / phim liên quan; giới hạn tốc độ `record_feed_signals`; kiểm tra 18+ phía server theo nền tảng; embedding nội dung nội bộ (`pgvector` + model chạy trong hạ tầng Nga theo 152-ФЗ) hoặc Implicit ALS huấn luyện offline khi lượng tương tác đủ lớn.
- **Thứ tự deploy lên production (khi sẵn sàng):** chạy `deploy/scripts/apply-migrations.sh` (áp `20261208000100_reco_feedback_impressions.sql`) → kiểm tra `deploy/scripts/refresh-reco.sh` (đã thêm `prune_reco_impressions()`) → phát hành bản Flutter app có nút «Не интересно» (các bản app cũ vẫn tương thích hoàn toàn vì RPC giữ nguyên signature và JSON trả về).
