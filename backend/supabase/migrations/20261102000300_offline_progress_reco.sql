-- App ghi tiến độ qua hàng đợi offline save_progress_at (20261101000300), không qua save_progress.
-- Ghi thêm episode_views để gợi ý vẫn thấy tập đã xem / xem hết; vị trí lớn nhất của tập
-- không bao giờ giảm nên bản ghi offline đến muộn vẫn an toàn. watch_history giữ quy tắc
-- "bản mới hơn thắng" như cũ.
create or replace function public.save_progress_at(p_drama_id uuid,p_episode_number integer,
  p_position_seconds integer,p_watched_at timestamptz) returns json
language plpgsql security definer set search_path='' as $$
declare uid uuid:=public._require_user(); changed integer; v_e public.episodes;
begin
  if p_watched_at is null or p_episode_number is null or p_position_seconds is null then
    raise exception 'BAD_PROGRESS';
  end if;
  -- Removed episodes are no longer eligible for the continue list.
  select e.* into v_e from public.episodes e join public.dramas d on d.id=e.drama_id
    where d.id=p_drama_id and d.is_published and e.episode_number=p_episode_number;
  if not found then
    return json_build_object('saved',false);
  end if;
  perform public._upsert_episode_view(uid, v_e, p_position_seconds);
  insert into public.watch_history(user_id,drama_id,episode_number,position_seconds,updated_at)
    values(uid,p_drama_id,p_episode_number,greatest(p_position_seconds,0),least(p_watched_at,now()))
  on conflict(user_id,drama_id) do update set episode_number=excluded.episode_number,
    position_seconds=excluded.position_seconds,updated_at=excluded.updated_at
    where public.watch_history.updated_at<=excluded.updated_at;
  get diagnostics changed=row_count;
  return json_build_object('saved',changed>0);
end $$;
revoke all on function public.save_progress_at(uuid,integer,integer,timestamptz) from public,anon;
grant execute on function public.save_progress_at(uuid,integer,integer,timestamptz) to authenticated;
