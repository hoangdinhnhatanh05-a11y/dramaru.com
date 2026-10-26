-- Phim 18+ bị ẩn khỏi mọi danh sách (trang chủ, thể loại, tìm kiếm) cho đến khi người xem tự bật
-- «Показывать сериалы 18+» và xác nhận đủ 18 tuổi (436-ФЗ; app trên App Store ghi 16+).
-- App và trang web gửi p_include_adult = true sau khi người xem đã xác nhận trên thiết bị / trình duyệt đó.
-- Đây là tự khai tuổi, giống câu hỏi «Мне исполнилось 18 лет», không phải kiểm soát truy cập:
-- trang phim và trình phát vẫn hỏi tuổi trước khi phát phim 18+.
-- Feed tự phát («Рекомендации») không bao giờ có phim 18+ (migration 20261024001300).

drop function if exists public.search_dramas(text);
create function public.search_dramas(p_query text, p_include_adult boolean default false)
returns json
language sql stable security definer set search_path = '' as $$
  with q as (select '%' || extensions.unaccent(lower(btrim(coalesce(p_query, '')))) || '%' as pattern)
  select coalesce(json_agg(public._drama_meta(d) order by d.play_count desc), '[]'::json)
  from public.dramas d, q
  where d.is_published
    and (coalesce(p_include_adult, false) or d.age_rating < 18)
    and char_length(btrim(coalesce(p_query, ''))) > 0
    and (extensions.unaccent(lower(d.title)) like q.pattern
         or extensions.unaccent(lower(array_to_string(d.tags, ' '))) like q.pattern)
$$;

drop function if exists public.get_drama_catalog(text, text, int, int);
create function public.get_drama_catalog(
  p_sort text default 'popular',
  p_tag text default null,
  p_offset int default 0,
  p_page_size int default 30,
  p_include_adult boolean default false)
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
      and (coalesce(p_include_adult, false) or x.age_rating < 18)
      and (p_tag is null or p_tag = any (x.tags))
    order by rn
    offset greatest(p_offset, 0)
    limit least(greatest(p_page_size, 1), 60)
  ) s
  join public.dramas d on d.id = s.id
$$;

-- thể loại chỉ có phim 18+ thì không hiện thành tab khi người xem chưa bật 18+
drop function if exists public.get_drama_genres(int);
create function public.get_drama_genres(p_limit int default 12, p_include_adult boolean default false)
returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(g.tag order by g.n desc, g.tag), '[]'::json)
  from (
    select t.tag, count(*) as n
    from public.dramas d, unnest(d.tags) as t(tag)
    where d.is_published
      and (coalesce(p_include_adult, false) or d.age_rating < 18)
      and btrim(t.tag) <> ''
    group by t.tag
    order by count(*) desc, t.tag
    limit least(greatest(p_limit, 1), 30)
  ) g
$$;
