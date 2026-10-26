-- End-of-series recommendations: published metadata only. Episode access is
-- still checked by get_drama_list when the viewer chooses another drama.
create or replace function public.get_related_dramas(
  p_drama_id uuid,
  p_limit int default 6,
  p_include_adult boolean default false)
returns json
language sql stable security definer set search_path = '' as $$
  with source as (
    select * from public.dramas where id = p_drama_id and is_published
  ), candidates as (
    select d.id, d.play_count, d.created_at,
      (select count(distinct lower(btrim(tag)))
       from unnest(d.tags) as tag
       where btrim(tag) <> '' and lower(btrim(tag)) in
         (select lower(btrim(tag)) from unnest(s.tags) as tag)) as shared_tags,
      row_number() over (
        partition by coalesce('group:' || d.season_group, 'drama:' || d.id::text)
        order by d.season_number nulls last, d.created_at, d.id) as season_rank
    from public.dramas d cross join source s
    where d.is_published and d.id <> s.id
      and (s.season_group is null or d.season_group is distinct from s.season_group)
      and (coalesce(p_include_adult, false) or d.age_rating < 18)
      and exists (select 1 from public.episodes e where e.drama_id = d.id)
  ), ranked as (
    select id, row_number() over (
      order by shared_tags desc, play_count desc, created_at desc, id) as rn
    from candidates where season_rank = 1
    order by rn
    limit least(greatest(coalesce(p_limit, 6), 1), 12)
  )
  select coalesce(json_agg(public._drama_meta(d) order by r.rn), '[]'::json)
  from ranked r join public.dramas d on d.id = r.id
$$;

revoke all on function public.get_related_dramas(uuid, int, boolean) from public;
grant execute on function public.get_related_dramas(uuid, int, boolean) to anon, authenticated;
