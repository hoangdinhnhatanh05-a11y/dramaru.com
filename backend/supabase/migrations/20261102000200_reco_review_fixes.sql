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
