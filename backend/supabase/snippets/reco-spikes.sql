-- Chỉ đọc, chạy bằng tài khoản admin/postgres. Phim có số người xem hôm nay (ngày UTC) vượt
-- trung bình + 4 độ lệch chuẩn của 14 ngày trước đó: tín hiệu để kiểm tra thủ công
-- (chiến dịch quảng cáo, bài đăng lan truyền hay bị bơm lượt), không phải kết luận gian lận.
-- Thay ngưỡng ở params nếu cần. Không dùng IP hay định danh tài khoản.
with params as (
  select (now() at time zone 'UTC')::date as today,
         14 as baseline_days,
         4.0 as sigmas,
         20 as minimum_viewers_today
), today as (
  select p.drama_id, p.viewers, p.weighted_viewers, p.plays
  from public.drama_daily_plays p, params
  where p.day = params.today
), baseline as (
  select p.drama_id,
         avg(coalesce(p.viewers, 0))::numeric(12, 2) as mean_viewers,
         coalesce(stddev_pop(p.viewers), 0)::numeric(12, 2) as sd_viewers,
         count(*) as days_with_views
  from public.drama_daily_plays p, params
  where p.day between params.today - params.baseline_days and params.today - 1
  group by p.drama_id
)
select d.id as drama_id, d.title, t.viewers as viewers_today, t.weighted_viewers,
       t.plays as plays_today, coalesce(b.mean_viewers, 0) as mean_viewers_14d,
       coalesce(b.sd_viewers, 0) as sd_viewers_14d, coalesce(b.days_with_views, 0) as days_with_views_14d,
       round((t.viewers - coalesce(b.mean_viewers, 0)) / nullif(b.sd_viewers, 0), 1) as z_score
from today t
cross join params
join public.dramas d on d.id = t.drama_id
left join baseline b on b.drama_id = t.drama_id
where t.viewers >= params.minimum_viewers_today
  and t.viewers > coalesce(b.mean_viewers, 0) + params.sigmas * coalesce(b.sd_viewers, 0)
order by z_score desc nulls first, viewers_today desc;
