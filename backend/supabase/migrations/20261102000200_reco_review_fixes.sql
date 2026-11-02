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


-- 5. Mở phim là tín hiệu dương +1 mỗi phim, không nhân theo số lần mở.
create or replace function public._reco_weights() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_object_agg(d.key, case when jsonb_typeof(s.v->d.key) = 'number'
      then to_jsonb(least(greatest((s.v->>d.key)::numeric, 0), 10)) else d.value end)
  from jsonb_each('{"affinity":0.50,"hot7d":0.25,"freshness":0.15,"random":0.10,
    "general_hot7d":0.60,"general_freshness":0.25,"general_editorial":0.15,
    "finished":3,"favorite":3,"three_completed":2,"first_episode":0.5,
    "skip":1,"open":1,"genre":2,"next_season":1}'::jsonb) d
  cross join (select public._setting('reco_weights') v) s
$$;

-- Giữ nguyên trọng số đã chỉnh; chỉ bổ sung khóa mới khi chưa có.
update public.app_settings set value = value || '{"open":1}'::jsonb
where key = 'reco_weights' and not (value ? 'open');

create or replace function public._reco_candidates(p_include_adult boolean, p_feed boolean, p_exclude uuid[])
returns table(id uuid, score double precision, main_tag text, outside_top boolean, tier int)
language sql volatile security definer set search_path = '' as $$
  with config as materialized (
    select public._require_user() uid, public._reco_enabled(auth.uid()) enabled, public._reco_weights() w
  ), history as materialized (select * from public._reco_history()),
  signals as materialized (select s.* from public.feed_signals s, config c where s.user_id=c.uid and c.enabled),
  favorites as materialized (select f.* from public.favorites f, config c where f.user_id=c.uid and c.enabled),
  prefs as materialized (select p.* from public.user_genre_prefs p, config c where p.user_id=c.uid and c.enabled),
  interactions as materialized (
    select drama_id from history union select drama_id from favorites
    union select drama_id from signals where skip_count > 0 or open_count > 0
  ), mode as (
    select c.*, c.enabled and ((select count(*) from interactions) >= 2 or exists(select 1 from prefs)) personal from config c
  ), drama_points as (
    select i.drama_id,
      ((case when h.finished then (m.w->>'finished')::float8 else 0 end)
       + (case when f.drama_id is not null then (m.w->>'favorite')::float8 else 0 end)
       + (case when h.completed_count >= 3 then (m.w->>'three_completed')::float8 else 0 end)
       + (case when h.first_seconds >= 30 and not exists(
           select 1 from public.episode_views v join public.episodes e on e.id=v.episode_id
           where v.user_id=m.uid and v.drama_id=i.drama_id and e.episode_number>1 and v.max_position_seconds>0)
          then (m.w->>'first_episode')::float8 else 0 end)
       + (case when s.open_count > 0 then (m.w->>'open')::float8 else 0 end)
       - least(coalesce(s.skip_count,0),3) * (m.w->>'skip')::float8)
       * power(0.5, greatest(extract(epoch from (now()-greatest(h.last_at,f.created_at,s.last_skip_at,s.last_open_at))),0)::float8 / 2592000) points
    from interactions i cross join mode m left join history h using(drama_id)
      left join favorites f using(drama_id) left join signals s using(drama_id) where m.personal
  ), tag_points as materialized (
    select tag, sum(points) points from (
      select lower(btrim(t)) tag, dp.points from drama_points dp join public.dramas d on d.id=dp.drama_id cross join unnest(d.tags) t
      union all select p.tag, (m.w->>'genre')::float8 from prefs p cross join mode m where m.personal
    ) a group by tag
  ), top_tags as materialized (select tag from tag_points order by points desc, tag limit 3),
  hot as (select p.drama_id, ln(1+sum(p.plays))::float8 heat from public.drama_daily_plays p
    where p.day between (now() at time zone 'UTC')::date-6 and (now() at time zone 'UTC')::date group by p.drama_id),
  base as materialized (
    select d.*, m.personal, m.enabled, m.w,
      coalesce(h.finished,false) and m.enabled finished,
      m.enabled and exists(select 1 from public.watch_history wh where wh.user_id=m.uid and wh.drama_id=d.id) watching,
      s.previous_skip_at >= now()-interval '14 days' skipped,
      coalesce(s.shown_count,0)>0 shown, coalesce(s.skip_count,0)>0 ever_skipped,
      coalesce((select sum(tp.points) from unnest(d.tags) t join tag_points tp on tp.tag=lower(btrim(t))),0) affinity,
      coalesce(hot.heat,0) heat,
      least(1.0,greatest(0.0,(60-extract(epoch from(now()-d.created_at))/86400)/53))::float8 fresh,
      not exists(select 1 from unnest(d.tags) t join top_tags tt on tt.tag=lower(btrim(t))) outside,
      case when m.enabled and d.season_group is not null and exists(
        select 1 from public.dramas prev join history ph on ph.drama_id=prev.id
          where prev.season_group=d.season_group and prev.season_number=d.season_number-1 and ph.finished)
        then (m.w->>'next_season')::float8 else 0 end bonus
    from public.dramas d cross join mode m left join history h on h.drama_id=d.id
    left join signals s on s.drama_id=d.id left join hot on hot.drama_id=d.id
    where d.is_published and (coalesce(p_include_adult,false) and not p_feed or d.age_rating<18)
      and (not p_feed or d.free_episodes>=1)
      and exists(select 1 from public.episodes e where e.drama_id=d.id and e.episode_number=1)
  ), normalized as (
    select b.*,
      case when max(affinity) over() > min(affinity) over()
        then (affinity-min(affinity) over())/(max(affinity) over()-min(affinity) over())
        when affinity>0 then 1 else 0 end a,
      heat / nullif(max(heat) over(),0) hot_score,
      case when max(sort_order) over()=min(sort_order) over() then 1 else
        (max(sort_order) over()::float8-sort_order)/(max(sort_order) over()::float8-min(sort_order) over()) end editorial,
      row_number() over(partition by coalesce('g:'||season_group,'d:'||id::text)
        order by finished, season_number nulls last, created_at, id) season_rank
    from base b
  )
  select n.id,
    case when personal then (w->>'affinity')::float8*a + (w->>'hot7d')::float8*coalesce(hot_score,0)
      + (w->>'freshness')::float8*fresh + (w->>'random')::float8*random() + bonus
    else (w->>'general_hot7d')::float8*coalesce(hot_score,0) + (w->>'general_freshness')::float8*fresh
      + (w->>'general_editorial')::float8*editorial + bonus end,
    coalesce(lower(btrim(tags[1])), ''), outside,
    case when n.id=any(p_exclude) then 3
      when finished or watching or coalesce(skipped,false) then 2
      when shown then case when ever_skipped then 2 else 1 end else 0 end
  from normalized n where season_rank=1
    and (p_feed or not (finished or watching or coalesce(skipped,false)))
$$;


revoke all on function public._reco_weights(), public._reco_candidates(boolean,boolean,uuid[])
  from public, anon, authenticated;
