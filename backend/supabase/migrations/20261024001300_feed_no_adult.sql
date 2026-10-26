-- Tab «Рекомендации» tự phát tập 1 ngay khi lướt tới, không có bước hỏi tuổi; vì vậy phim 18+
-- không vào feed. Phim 18+ vẫn có trong danh mục, tìm kiếm và trang phim: app hỏi «Мне исполнилось
-- 18 лет» trước khi mở trình phát (436-ФЗ).
create or replace function public.get_drama_feed(p_offset int default 0, p_page_size int default 10)
returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(json_build_object(
           'drama_meta', public._drama_meta(d),
           'video_meta', public._video_meta(e, d, true))
         order by d.sort_order, d.created_at desc, d.id), '[]'::json)
  from public.dramas d
  join public.episodes e on e.drama_id = d.id and e.episode_number = 1
  where d.id in (select id from public.dramas
                 where is_published and free_episodes >= 1 and age_rating < 18
                 order by sort_order, created_at desc, id
                 offset greatest(p_offset, 0) limit least(greatest(p_page_size, 1), 50))
$$;
