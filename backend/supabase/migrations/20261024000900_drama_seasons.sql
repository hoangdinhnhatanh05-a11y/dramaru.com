-- Các phần (Сезон 1, 2, ...) của cùng một bộ, theo đúng định dạng DramaMeta để app mở thẳng trình phát.
create or replace function public.get_drama_seasons(p_season_group text) returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(public._drama_meta(d) order by d.season_number, d.created_at), '[]'::json)
  from public.dramas d
  where d.is_published
    and p_season_group is not null
    and d.season_group = p_season_group
$$;
