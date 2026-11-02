-- Sửa sau review; migration 20261102000100 đã áp dụng nên giữ nguyên.
-- 1. Tiến độ tập dùng cho gợi ý tách khỏi «Продолжить просмотр».
create or replace function public._upsert_episode_view(
  uid uuid, episode public.episodes, p_position_seconds int)
returns numeric language plpgsql security definer set search_path = '' as $$
declare
  v_pos numeric := least(greatest(coalesce(p_position_seconds, 0), 0), 86400,
    coalesce(nullif(greatest(episode.duration_seconds, 0), 0), 86400));
begin
  insert into public.episode_views(user_id, episode_id, drama_id, max_position_seconds, completed)
    values(uid, episode.id, episode.drama_id, v_pos,
      coalesce(episode.duration_seconds > 0 and
        (v_pos >= episode.duration_seconds * .9 or v_pos >= episode.duration_seconds - 5), false))
    on conflict(user_id, episode_id) do update set
      max_position_seconds = least(greatest(public.episode_views.max_position_seconds, excluded.max_position_seconds),
        86400, coalesce(nullif(greatest(episode.duration_seconds, 0), 0), 86400)),
      completed = public.episode_views.completed or excluded.completed, last_at = now();
  return v_pos;
end $$;

create or replace function public.save_progress(p_drama_id uuid, p_episode_number int, p_position_seconds int)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_e public.episodes;
  v_pos numeric;
begin
  if not exists(select 1 from auth.users where id = v_uid) then return; end if;
  select e.* into v_e from public.episodes e join public.dramas d on d.id = e.drama_id
    where d.id = p_drama_id and d.is_published and e.episode_number = p_episode_number;
  if not found then return; end if;
  v_pos := public._upsert_episode_view(v_uid, v_e, p_position_seconds);
  insert into public.watch_history(user_id, drama_id, episode_number, position_seconds, updated_at)
    values(v_uid, p_drama_id, p_episode_number, floor(v_pos)::int, now())
    on conflict(user_id, drama_id) do update set episode_number = excluded.episode_number,
      position_seconds = excluded.position_seconds, updated_at = excluded.updated_at;
end $$;

create or replace function public.record_feed_view(p_drama_id uuid, p_position_seconds int)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_e public.episodes;
begin
  -- Cùng quy tắc với save_progress: tài khoản đã xóa / phim nháp / thiếu tập thì bỏ qua.
  if not exists(select 1 from auth.users where id = v_uid) then return; end if;
  select e.* into v_e from public.episodes e join public.dramas d on d.id = e.drama_id
    where d.id = p_drama_id and d.is_published and e.episode_number = 1;
  if not found then return; end if;
  perform public._upsert_episode_view(v_uid, v_e, p_position_seconds);
end $$;

revoke all on function public._upsert_episode_view(uuid,public.episodes,int) from public, anon, authenticated;
revoke all on function public.record_feed_view(uuid,int), public.save_progress(uuid,int,int) from public, anon;
grant execute on function public.record_feed_view(uuid,int), public.save_progress(uuid,int,int) to authenticated;

-- 2. Một truy vấn liên quan công khai cho web; RPC riêng có cá nhân hóa cho app.
create or replace function public._related_dramas(
  p_drama_id uuid,
  p_limit int,
  p_include_adult boolean, p_exclude_finished boolean)
returns json
language sql stable security definer set search_path = '' as $$
  with finished as materialized (select h.drama_id from public._reco_history() h
    where h.finished and auth.uid() is not null and coalesce(p_exclude_finished, false)), source as (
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
      and not exists(select 1 from finished f where f.drama_id=d.id)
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


create or replace function public.get_related_dramas(
  p_drama_id uuid, p_limit int default 6, p_include_adult boolean default false)
returns json language sql stable security definer set search_path = '' as $$
  select public._related_dramas(p_drama_id, p_limit, p_include_adult, false)
$$;

create or replace function public.get_related_dramas_for_me(
  p_drama_id uuid, p_limit int default 6, p_include_adult boolean default false)
returns json language plpgsql stable security definer set search_path = '' as $$
declare v_uid uuid := public._require_user();
begin
  return public._related_dramas(p_drama_id, p_limit, p_include_adult, public._reco_enabled(v_uid));
end $$;

revoke all on function public._related_dramas(uuid,int,boolean,boolean) from public, anon, authenticated;
revoke all on function public.get_related_dramas(uuid,int,boolean) from public;
grant execute on function public.get_related_dramas(uuid,int,boolean) to anon, authenticated;
revoke all on function public.get_related_dramas_for_me(uuid,int,boolean) from public, anon;
grant execute on function public.get_related_dramas_for_me(uuid,int,boolean) to authenticated;
