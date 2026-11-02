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

-- 3. Rút toàn bộ đồng ý xử lý dữ liệu cũng dừng cá nhân hóa.
create or replace function public._reco_enabled(uid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select not exists (
    select 1 from (
      select distinct on (consent_type) granted
      from public.consents
      where user_id = uid and consent_type in ('recommendations', 'pd_processing')
      order by consent_type, created_at desc, id desc
    ) latest where not granted
  )
$$;
revoke all on function public._reco_enabled(uuid) from public, anon, authenticated;

create or replace function public.record_consent(
  p_type text, p_version text, p_source text, p_granted boolean default true)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_headers json := nullif(current_setting('request.headers', true), '')::json;
  v_granted boolean := coalesce(p_granted, true);
  v_last public.consents;
  v_row public.consents;
begin
  if p_type is null or p_type not in ('pd_processing', 'terms', 'marketing', 'cookies', 'recommendations') then
    raise exception 'BAD_CONSENT_TYPE';
  end if;
  if p_source is null or p_source not in ('web', 'ios', 'android') then
    raise exception 'BAD_SOURCE';
  end if;
  if p_version is null or p_version !~ '^[A-Za-z0-9._-]{1,64}$' then
    raise exception 'BAD_VERSION';
  end if;

  -- khóa theo user để hai lần gọi cùng lúc không cùng lọt qua bước đếm / kiểm tra
  perform pg_advisory_xact_lock(hashtextextended('consents:' || v_uid::text, 0));
  if p_type in ('recommendations', 'pd_processing') and not v_granted then
    delete from public.feed_signals where user_id = v_uid;
    delete from public.user_genre_prefs where user_id = v_uid;
  end if;
  if v_granted then
    if (select count(*) from public.consents
         where user_id = v_uid and granted
           and created_at > now() - interval '1 hour') >= 20 then
      raise exception 'TOO_MANY_REQUESTS';
    end if;
  else
    select * into v_last from public.consents
     where user_id = v_uid and consent_type = p_type
     order by created_at desc, id desc
     limit 1;
    if found and not v_last.granted then
      return json_build_object('id', v_last.id, 'created_at', v_last.created_at);
    end if;
  end if;

  insert into public.consents (user_id, consent_type, document_version, granted, source, ip, user_agent)
  values (v_uid, p_type, p_version, v_granted, p_source,
          public._request_ip(), left(v_headers ->> 'user-agent', 500))
  returning * into v_row;

  return json_build_object('id', v_row.id, 'created_at', v_row.created_at);
end;
$$;

revoke execute on function public.record_consent(text, text, text, boolean) from public, anon;
grant execute on function public.record_consent(text, text, text, boolean) to authenticated;

