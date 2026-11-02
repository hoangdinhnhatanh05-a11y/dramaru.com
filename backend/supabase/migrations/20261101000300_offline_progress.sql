-- A delayed offline write must never overwrite newer progress from another device.
create function public.save_progress_at(p_drama_id uuid,p_episode_number integer,
  p_position_seconds integer,p_watched_at timestamptz) returns json
language plpgsql security definer set search_path='' as $$
declare uid uuid:=public._require_user(); changed integer;
begin
  if p_watched_at is null or p_episode_number is null or p_position_seconds is null then
    raise exception 'BAD_PROGRESS';
  end if;
  -- Removed episodes are no longer eligible for the continue list.
  if not exists(select 1 from public.episodes e join public.dramas d on d.id=e.drama_id
    where d.id=p_drama_id and d.is_published and e.episode_number=p_episode_number) then
    return json_build_object('saved',false);
  end if;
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

create or replace function public.get_drama_progress(p_drama_id uuid) returns json
language sql stable security definer set search_path='' as $$
  select json_build_object('episode_number',episode_number,'position_seconds',position_seconds,'updated_at',updated_at)
  from public.watch_history where user_id=auth.uid() and drama_id=p_drama_id
$$;
