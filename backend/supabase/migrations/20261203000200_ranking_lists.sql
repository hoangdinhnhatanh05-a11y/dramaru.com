-- Danh sách chung dùng chung cho web và app (xem docs/recommendations.md, mục «Danh sách chung»).
--   trending  = người xem gần đây, giảm dần theo thời gian         (drama_rank_stats.trend)
--   top       = tỷ lệ xem tiếp, cận dưới Wilson                    (drama_rank_stats.top)
--   new       = ngày đăng                                           (dramas.published_at)
--   popular   = thứ tự biên tập («Выбор редакции» trong app)        (dramas.sort_order)
--   recommended = cá nhân hóa khi đăng nhập, ngược lại công thức chung 0.60·hot + 0.25·fresh + 0.15·editorial
-- Các RPC đều gọi _ensure_drama_rank_stats() nên là volatile.

-- ------------------------------------------------------------------ điểm chung
-- Cùng công thức với nhánh không cá nhân hóa của _reco_candidates; hot = ln(1 + người xem có trọng số 7 ngày).
create function public._general_scores(p_include_adult boolean)
returns table(id uuid, score double precision)
language sql stable security definer set search_path = '' as $$
  with cfg as (select public._reco_weights() w),
  hot as (
    select p.drama_id, ln(1 + sum(p.weighted_viewers))::float8 heat from public.drama_daily_plays p
    where p.day between (now() at time zone 'UTC')::date - 6 and (now() at time zone 'UTC')::date
    group by p.drama_id
  ), base as (
    select d.id, d.sort_order, coalesce(hot.heat, 0) heat,
      least(1.0, greatest(0.0, (60 - extract(epoch from (now() - coalesce(d.published_at, d.created_at))) / 86400) / 53))::float8 fresh,
      row_number() over (partition by coalesce('g:' || d.season_group, 'd:' || d.id::text)
        order by d.season_number nulls last, d.created_at, d.id) season_rank
    from public.dramas d left join hot on hot.drama_id = d.id
    where d.is_published and (coalesce(p_include_adult, false) or d.age_rating < 18)
      and exists(select 1 from public.episodes e where e.drama_id = d.id and e.episode_number = 1)
  ), normalized as (
    select b.*, heat / nullif(max(heat) over (), 0) hot_score,
      case when max(sort_order) over () = min(sort_order) over () then 1 else
        (max(sort_order) over ()::float8 - sort_order) / (max(sort_order) over ()::float8 - min(sort_order) over ()) end editorial
    from base b where season_rank = 1
  )
  select n.id, (c.w->>'general_hot7d')::float8 * coalesce(n.hot_score, 0) + (c.w->>'general_freshness')::float8 * n.fresh
    + (c.w->>'general_editorial')::float8 * n.editorial
  from normalized n cross join cfg c
$$;

-- ------------------------------------------------------------------ cá nhân hóa
-- Bản 4 tham số: p_seed khác null thì phần ngẫu nhiên cố định theo seed, để phân trang danh mục
-- không lặp/mất phim giữa các trang. hot dùng số người xem theo ngày; fresh dùng ngày đăng.
create function public._reco_candidates(p_include_adult boolean, p_feed boolean, p_exclude uuid[], p_seed text)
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
  hot as (select p.drama_id, ln(1+sum(p.weighted_viewers))::float8 heat from public.drama_daily_plays p
    where p.day between (now() at time zone 'UTC')::date-6 and (now() at time zone 'UTC')::date group by p.drama_id),
  base as materialized (
    select d.*, m.personal, m.enabled, m.w,
      coalesce(h.finished,false) and m.enabled finished,
      m.enabled and exists(select 1 from public.watch_history wh where wh.user_id=m.uid and wh.drama_id=d.id) watching,
      s.previous_skip_at >= now()-interval '14 days' skipped,
      coalesce(s.shown_count,0)>0 shown, coalesce(s.skip_count,0)>0 ever_skipped,
      coalesce((select sum(tp.points) from unnest(d.tags) t join tag_points tp on tp.tag=lower(btrim(t))),0) affinity,
      coalesce(hot.heat,0) heat,
      least(1.0,greatest(0.0,(60-extract(epoch from(now()-coalesce(d.published_at,d.created_at)))/86400)/53))::float8 fresh,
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
      + (w->>'freshness')::float8*fresh
      + (w->>'random')::float8*(case when p_seed is null then random()
          else abs(hashtextextended(p_seed || n.id::text, 0) % 1000000) / 1000000.0 end)
      + bonus
    else (w->>'general_hot7d')::float8*coalesce(hot_score,0) + (w->>'general_freshness')::float8*fresh
      + (w->>'general_editorial')::float8*editorial + bonus end,
    coalesce(lower(btrim(tags[1])), ''), outside,
    case when n.id=any(p_exclude) then 3
      when finished or watching or coalesce(skipped,false) then 2
      when shown then case when ever_skipped then 2 else 1 end else 0 end
  from normalized n where season_rank=1
    and (p_feed or not (finished or watching or coalesce(skipped,false)))
$$;

-- Bản 3 tham số cũ (feed, «Для вас») giữ ngẫu nhiên theo từng request.
create or replace function public._reco_candidates(p_include_adult boolean, p_feed boolean, p_exclude uuid[])
returns table(id uuid, score double precision, main_tag text, outside_top boolean, tier int)
language sql volatile security definer set search_path = '' as $$
  select * from public._reco_candidates(p_include_adult, p_feed, p_exclude, null::text)
$$;

-- ------------------------------------------------------------------ RPC danh sách
drop function if exists public.get_drama_channel();
create function public.get_drama_channel(p_include_adult boolean default false) returns json
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public._ensure_drama_rank_stats();
  return (
    with pub as (
      select d.* from public.dramas d
      where d.is_published and (coalesce(p_include_adult, false) or d.age_rating < 18)
    )
    select json_build_object(
      'loop', coalesce((
        select json_agg(public._drama_meta(d) order by d.sort_order, d.published_at desc, d.id)
        from public.dramas d join (select id from pub where 'banner' = any (sections)
              order by sort_order, published_at desc, id limit 8) x on x.id = d.id), '[]'::json),
      'trending', coalesce((
        select json_agg(public._drama_meta(d) order by x.trend desc, d.published_at desc, d.id)
        from (select p.id, coalesce(s.trend, 0) trend from pub p left join public.drama_rank_stats s on s.drama_id = p.id
              order by trend desc, p.published_at desc, p.id limit 10) x
        join public.dramas d on d.id = x.id), '[]'::json),
      'top', coalesce((
        select json_agg(public._drama_meta(d) order by x.top desc, x.trend desc, d.id)
        from (select p.id, coalesce(s.top, 0) top, coalesce(s.trend, 0) trend
              from pub p left join public.drama_rank_stats s on s.drama_id = p.id
              order by top desc, trend desc, p.id limit 10) x
        join public.dramas d on d.id = x.id), '[]'::json),
      'new', coalesce((
        select json_agg(public._drama_meta(d) order by d.published_at desc, d.id)
        from public.dramas d join (select id from pub order by published_at desc, id limit 10) x on x.id = d.id), '[]'::json),
      'recommend', coalesce((
        select json_agg(public._drama_meta(d) order by g.score desc, d.id)
        from (select * from public._general_scores(p_include_adult) order by score desc, id limit 60) g
        join public.dramas d on d.id = g.id), '[]'::json)
    ));
end $$;

drop function if exists public.get_drama_catalog(text, text, int, int, boolean);
create function public.get_drama_catalog(
  p_sort text default 'popular',
  p_tag text default null,
  p_offset int default 0,
  p_page_size int default 30,
  p_include_adult boolean default false)
returns json
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public._ensure_drama_rank_stats();
  return (
    select coalesce(json_agg(public._drama_meta(d) order by s.rn), '[]'::json)
    from (
      select x.id,
             row_number() over (order by
               case when p_sort = 'popular' then x.sort_order end asc nulls last,
               case when p_sort = 'new' then x.published_at end desc nulls last,
               case when p_sort = 'top' then coalesce(r.top, 0) end desc nulls last,
               coalesce(r.trend, 0) desc, x.published_at desc nulls last, x.id) as rn
      from public.dramas x left join public.drama_rank_stats r on r.drama_id = x.id
      where x.is_published
        and (coalesce(p_include_adult, false) or x.age_rating < 18)
        and (p_tag is null or p_tag = any (x.tags))
      order by rn
      offset greatest(coalesce(p_offset, 0), 0)
      limit least(greatest(coalesce(p_page_size, 30), 1), 60)
    ) s
    join public.dramas d on d.id = s.id);
end $$;

-- Chip thể loại xếp theo tổng độ hot của phim mang thẻ, rồi số phim; tối đa 200 thẻ.
drop function if exists public.get_drama_genres(int, boolean);
create function public.get_drama_genres(p_limit int default 12, p_include_adult boolean default false)
returns json
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public._ensure_drama_rank_stats();
  return (
    select coalesce(json_agg(g.tag order by g.heat desc, g.n desc, g.tag), '[]'::json)
    from (
      select t.tag, count(*) as n, sum(coalesce(r.trend, 0)) as heat
      from public.dramas d cross join unnest(d.tags) as t(tag)
        left join public.drama_rank_stats r on r.drama_id = d.id
      where d.is_published
        and (coalesce(p_include_adult, false) or d.age_rating < 18)
        and btrim(t.tag) <> ''
      group by t.tag
      order by sum(coalesce(r.trend, 0)) desc, count(*) desc, t.tag
      limit least(greatest(coalesce(p_limit, 12), 1), 200)
    ) g);
end $$;

create or replace function public.search_dramas(p_query text, p_include_adult boolean default false)
returns json
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform public._ensure_drama_rank_stats();
  return (
    with raw as (select left(btrim(coalesce(p_query, '')), 100) as v),
         q as (select '%' || extensions.unaccent(lower(v)) || '%' as pattern from raw)
    select coalesce(json_agg(public._drama_meta(d) order by coalesce(r.trend, 0) desc, d.play_count desc, d.id), '[]'::json)
    from public.dramas d left join public.drama_rank_stats r on r.drama_id = d.id, q, raw
    where d.is_published
      and (coalesce(p_include_adult, false) or d.age_rating < 18)
      and char_length(raw.v) > 0
      and (extensions.unaccent(lower(d.title)) like q.pattern
           or extensions.unaccent(lower(array_to_string(d.tags, ' '))) like q.pattern));
end $$;

-- Phim liên quan: tổng IDF của thẻ trùng (thẻ hiếm như «Путешествие во времени» nặng hơn «Романтика»),
-- hòa điểm thì phim đang hot hơn, rồi tổng lượt xem, rồi phim mới hơn.
create or replace function public._related_dramas(
  p_drama_id uuid,
  p_limit int,
  p_include_adult boolean, p_exclude_finished boolean)
returns json
language sql volatile security definer set search_path = '' as $$
  with ensure as materialized (select public._ensure_drama_rank_stats()),
  finished as materialized (select h.drama_id from public._reco_history() h
    where h.finished and auth.uid() is not null and coalesce(p_exclude_finished, false)), source as (
    select * from public.dramas where id = p_drama_id and is_published
  ), source_tags as materialized (
    select distinct lower(btrim(tag)) tag from source s cross join unnest(s.tags) tag where btrim(tag) <> ''
  ), idf as materialized (
    select i.tag, i.idf from public._tag_idf() i join source_tags st on st.tag = i.tag
  ), candidates as (
    select d.id, coalesce(r.trend, 0) trend, d.play_count, coalesce(d.published_at, d.created_at) published_at,
      (select coalesce(sum(i.idf), 0) from idf i
       where i.tag in (select lower(btrim(tag)) from unnest(d.tags) tag)) as shared,
      row_number() over (
        partition by coalesce('group:' || d.season_group, 'drama:' || d.id::text)
        order by d.season_number nulls last, d.created_at, d.id) as season_rank
    from public.dramas d cross join source s cross join ensure
      left join public.drama_rank_stats r on r.drama_id = d.id
    where d.is_published and d.id <> s.id
      and not exists(select 1 from finished f where f.drama_id=d.id)
      and (s.season_group is null or d.season_group is distinct from s.season_group)
      and (coalesce(p_include_adult, false) or d.age_rating < 18)
      and exists (select 1 from public.episodes e where e.drama_id = d.id)
  ), ranked as (
    select id, row_number() over (
      order by shared desc, trend desc, play_count desc, published_at desc, id) as rn
    from candidates where season_rank = 1
    order by rn
    limit least(greatest(coalesce(p_limit, 6), 1), 12)
  )
  select coalesce(json_agg(public._drama_meta(d) order by r.rn), '[]'::json)
  from ranked r join public.dramas d on d.id = r.id
$$;

create or replace function public.get_related_dramas(
  p_drama_id uuid, p_limit int default 6, p_include_adult boolean default false)
returns json language sql volatile security definer set search_path = '' as $$
  select public._related_dramas(p_drama_id, p_limit, p_include_adult, false)
$$;

create or replace function public.get_related_dramas_for_me(
  p_drama_id uuid, p_limit int default 6, p_include_adult boolean default false)
returns json language plpgsql volatile security definer set search_path = '' as $$
declare v_uid uuid := public._require_user();
begin
  return public._related_dramas(p_drama_id, p_limit, p_include_adult, public._reco_enabled(v_uid));
end $$;

-- «Рекомендуем» trên web: tài khoản đăng nhập theo điểm cá nhân (thứ tự cố định trong ngày để
-- phân trang ổn định), khách chưa đăng nhập theo công thức chung. Phim đang xem / đã xem hết /
-- vừa bỏ qua không vào danh sách khi gợi ý bật, như «Для вас».
create function public.get_recommended_catalog(
  p_tag text default null,
  p_offset int default 0,
  p_page_size int default 24,
  p_include_adult boolean default false)
returns json
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_offset int := greatest(coalesce(p_offset, 0), 0);
  v_limit int := least(greatest(coalesce(p_page_size, 24), 1), 60);
begin
  if v_uid is not null and exists(select 1 from auth.users where id = v_uid) then
    return (
      select coalesce(json_agg(public._drama_meta(d) order by x.rn), '[]'::json)
      from (
        select c.id, row_number() over (order by c.tier, c.score desc, c.id) rn
        from public._reco_candidates(p_include_adult, false, '{}',
          v_uid::text || ':' || ((now() at time zone 'UTC')::date)::text) c
        join public.dramas t on t.id = c.id
        where p_tag is null or p_tag = any (t.tags)
        order by rn offset v_offset limit v_limit
      ) x join public.dramas d on d.id = x.id);
  end if;
  return (
    select coalesce(json_agg(public._drama_meta(d) order by x.rn), '[]'::json)
    from (
      select g.id, row_number() over (order by g.score desc, g.id) rn
      from public._general_scores(p_include_adult) g join public.dramas t on t.id = g.id
      where p_tag is null or p_tag = any (t.tags)
      order by rn offset v_offset limit v_limit
    ) x join public.dramas d on d.id = x.id);
end $$;

revoke all on function public._general_scores(boolean), public._reco_candidates(boolean,boolean,uuid[],text),
  public._reco_candidates(boolean,boolean,uuid[]), public._related_dramas(uuid,int,boolean,boolean)
  from public, anon, authenticated;
revoke all on function public.get_drama_channel(boolean), public.get_drama_catalog(text,text,int,int,boolean),
  public.get_drama_genres(int,boolean), public.search_dramas(text,boolean), public.get_related_dramas(uuid,int,boolean),
  public.get_recommended_catalog(text,int,int,boolean) from public;
grant execute on function public.get_drama_channel(boolean), public.get_drama_catalog(text,text,int,int,boolean),
  public.get_drama_genres(int,boolean), public.search_dramas(text,boolean), public.get_related_dramas(uuid,int,boolean),
  public.get_recommended_catalog(text,int,int,boolean) to anon, authenticated;
revoke all on function public.get_related_dramas_for_me(uuid,int,boolean) from public, anon;
grant execute on function public.get_related_dramas_for_me(uuid,int,boolean) to authenticated;
