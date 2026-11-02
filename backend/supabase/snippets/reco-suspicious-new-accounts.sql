-- Chỉ đọc, chạy bằng tài khoản admin/postgres (auth.users không công khai).
-- Tín hiệu để kiểm tra thủ công, không phải kết luận gian lận hay lệnh khóa tài khoản.
-- Thay cửa sổ 24 giờ / ngưỡng 100 tại params nếu cần; ngày đếm khớp record_play (UTC).
-- last_play_counted_on chỉ giữ ngày gần nhất của từng cặp user/tập, nên truy vấn này
-- dùng cho ngày hiện tại, không dùng để tái dựng tổng lịch sử của tài khoản.
with params as (
  select (now() at time zone 'UTC')::date as counted_day,
         now() - interval '24 hours' as created_since,
         100::bigint as minimum_counted_plays
)
select u.id as user_id,
       u.created_at as account_created_at,
       u.is_anonymous,
       p.counted_day,
       count(*) as counted_episode_plays_today,
       count(distinct v.drama_id) as dramas_counted_today
from params p
join auth.users u on u.created_at >= p.created_since
join public.episode_views v on v.user_id = u.id and v.last_play_counted_on = p.counted_day
-- Thêm AND u.is_anonymous nếu chỉ cần rà soát tài khoản khách.
group by u.id, u.created_at, u.is_anonymous, p.counted_day, p.minimum_counted_plays
having count(*) >= p.minimum_counted_plays
order by counted_episode_plays_today desc, account_created_at desc, user_id;
