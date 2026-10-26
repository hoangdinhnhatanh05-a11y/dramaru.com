-- Trang chủ kiểu ReelShort trong app: hàng tab «Популярное / Новинки / Топ / thể loại...», mỗi tab là
-- lưới 3 cột tải dần theo trang.
--   p_sort = 'popular': thứ tự biên tập (sort_order), rồi lượt xem
--            'new':     mới ra mắt trước (created_at = ngày ra mắt khi nhập CSV có released_at)
--            'top':     nhiều lượt xem nhất
--   p_tag  = chỉ phim có thể loại này (một phần tử của dramas.tags); null = mọi phim
-- Phim 18+ vẫn có ở đây (app hỏi tuổi trước khi phát), khác với feed tự phát.
create or replace function public.get_drama_catalog(
  p_sort text default 'popular',
  p_tag text default null,
  p_offset int default 0,
  p_page_size int default 30)
returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(public._drama_meta(d) order by s.rn), '[]'::json)
  from (
    select x.id,
           row_number() over (order by
             case when p_sort = 'popular' then x.sort_order end asc nulls last,
             case when p_sort = 'new' then x.created_at end desc nulls last,
             x.play_count desc, x.created_at desc, x.id) as rn
    from public.dramas x
    where x.is_published
      and (p_tag is null or p_tag = any (x.tags))
    order by rn
    offset greatest(p_offset, 0)
    limit least(greatest(p_page_size, 1), 60)
  ) s
  join public.dramas d on d.id = s.id
$$;

-- Các thể loại cho hàng tab, nhiều phim nhất trước.
create or replace function public.get_drama_genres(p_limit int default 12)
returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(g.tag order by g.n desc, g.tag), '[]'::json)
  from (
    select t.tag, count(*) as n
    from public.dramas d, unnest(d.tags) as t(tag)
    where d.is_published and btrim(t.tag) <> ''
    group by t.tag
    order by count(*) desc, t.tag
    limit least(greatest(p_limit, 1), 30)
  ) g
$$;
