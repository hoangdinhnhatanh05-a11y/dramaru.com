-- The website confirms a maximum price before spending coins. Prices remain server-owned.
create function public.unlock_episodes_checked(p_drama_id uuid,p_episode_ids uuid[],p_max_cost integer)
returns json language plpgsql security definer set search_path='' as $$
declare uid uuid:=public._require_user(); drama public.dramas; remaining integer; targets integer; cost integer;
begin
  if p_max_cost is null or p_max_cost<0 then raise exception 'BAD_PRICE'; end if;
  perform 1 from public.profiles where id=uid for update;
  if not found then raise exception 'PROFILE_NOT_FOUND'; end if;
  select * into drama from public.dramas where id=p_drama_id and is_published for share;
  if not found then raise exception 'DRAMA_NOT_FOUND'; end if;
  perform 1 from public.app_settings where key='bulk_discount' for share;
  select count(*),count(*) filter(where e.id=any(p_episode_ids)) into remaining,targets
  from public.episodes e where e.drama_id=p_drama_id and e.episode_number>drama.free_episodes
    and not exists(select 1 from public.unlocks u where u.user_id=uid and u.episode_id=e.id);
  cost:=case when public._is_vip(uid) then 0 else public._bulk_price(drama.episode_price,targets,remaining) end;
  if cost>p_max_cost then raise exception 'PRICE_CHANGED'; end if;
  return public.unlock_episodes(p_drama_id,p_episode_ids);
end $$;
revoke all on function public.unlock_episodes_checked(uuid,uuid[],integer) from public,anon;
grant execute on function public.unlock_episodes_checked(uuid,uuid[],integer) to authenticated;
