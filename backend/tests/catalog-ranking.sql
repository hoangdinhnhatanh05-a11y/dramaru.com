\set ON_ERROR_STOP on
begin;
-- Dữ liệu local cô lập trong transaction; ẩn phim có sẵn để thứ tự chỉ gồm fixture.
update public.dramas set is_published = false;
create temporary table rank_ids(name text primary key, id uuid default gen_random_uuid());
insert into rank_ids(name) values
  ('user'), ('guest'),
  ('recent'), ('old-hit'), ('top-small'), ('top-big'), ('fresh'), ('aged'), ('adult'),
  ('source'), ('shares-rare'), ('shares-common'), ('late');
insert into rank_ids(name) select 'common-' || n from generate_series(1, 8) n;
insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  select id, id || '@example.invalid', now(), false from rank_ids where name = 'user';
insert into auth.users(id, is_anonymous) select id, true from rank_ids where name = 'guest';

insert into public.dramas(id, title, tags, is_published, age_rating, sort_order, created_at)
select id, '[TEST rank] ' || name,
  case when name = 'source' then array['Rank_Common', 'Rank_Rare']
       when name = 'shares-rare' then array['rank_rare']
       when name in ('shares-common') or name like 'common-%' then array['rank_common']
       when name in ('recent', 'old-hit') then array['rank_hot']
       else array['rank_cold'] end,
  name <> 'late', case when name = 'adult' then 18 else 16 end, 0,
  case when name = 'fresh' then now() - interval '1 day' else now() - interval '40 days' end
from rank_ids where name not in ('user', 'guest');
insert into public.episodes(drama_id, episode_number, video_url, duration_seconds)
select id, n, 'https://example.test/rank.mp4', 100
from rank_ids cross join generate_series(1, 4) n where name not in ('user', 'guest');
grant select on rank_ids to anon, authenticated;

-- 1. Ngày đăng: phim nhập với ngày trong quá khứ giữ ngày đó; đăng sau thì là lúc đăng; ẩn/đăng lại giữ nguyên.
do $$
declare late uuid := (select id from rank_ids where name = 'late'); first timestamptz;
begin
  assert (select published_at from public.dramas where id = (select id from rank_ids where name = 'aged'))
    = (select created_at from public.dramas where id = (select id from rank_ids where name = 'aged')), 'import keeps its date';
  assert (select published_at from public.dramas where id = late) is null, 'draft has no publish date';
  update public.dramas set is_published = true where id = late;
  first := (select published_at from public.dramas where id = late);
  assert first > now() - interval '1 minute', 'publishing stamps now';
  update public.dramas set is_published = false where id = late;
  update public.dramas set is_published = true where id = late;
  assert (select published_at from public.dramas where id = late) = first, 'republishing keeps the first date';
  update public.dramas set is_published = false where id = late;
end $$;

-- 2. Đếm người xem: một người xem nhiều tập = 1 người xem; khách được đếm với guest_weight, không có lịch sử.
do $$
declare d uuid := (select id from rank_ids where name = 'aged'); e record;
begin
  perform set_config('request.jwt.claim.sub', (select id::text from rank_ids where name = 'user'), true);
  for e in select id from public.episodes where drama_id = d loop perform public.record_play(e.id); end loop;
  assert (select plays from public.drama_daily_plays where drama_id = d) = 4, 'every episode still counts as a play';
  assert (select viewers from public.drama_daily_plays where drama_id = d) = 1, 'one viewer per drama per day';
  update public.episode_views set last_play_counted_on = last_play_counted_on - 1
    where drama_id = d and episode_id = (select id from public.episodes where drama_id = d and episode_number = 2);
  perform public.record_play((select id from public.episodes where drama_id = d and episode_number = 2));
  assert (select viewers from public.drama_daily_plays where drama_id = d) = 1, 'same viewer again today is not a new viewer';
  assert (select weighted_viewers from public.drama_daily_plays where drama_id = d) = 1;
  perform set_config('request.jwt.claim.sub', (select id::text from rank_ids where name = 'guest'), true);
  for e in select id from public.episodes where drama_id = d loop perform public.record_play(e.id); end loop;
  perform public.record_play((select id from public.episodes where drama_id = d and episode_number = 1));
  assert (select plays from public.drama_daily_plays where drama_id = d) = 9, 'guest episodes count once per day';
  assert (select viewers from public.drama_daily_plays where drama_id = d) = 2, 'guest is one more viewer';
  assert (select weighted_viewers from public.drama_daily_plays where drama_id = d) = 1.5, 'guests weigh 0.5';
  assert not exists(select 1 from public.episode_views where user_id = (select id from rank_ids where name = 'guest')),
    'guests keep no viewing history';
  assert (select count(*) from public.guest_plays where user_id = (select id from rank_ids where name = 'guest')) = 4;
  -- dấu của ngày cũ bị xóa ở lần đếm kế tiếp
  update public.guest_plays set day = day - 1 where user_id = (select id from rank_ids where name = 'guest');
  perform public.record_play((select id from public.episodes where drama_id = d and episode_number = 1));
  assert (select count(*) from public.guest_plays where user_id = (select id from rank_ids where name = 'guest')) = 1,
    'yesterday guest marks are removed';
  perform set_config('request.jwt.claim.sub', '', true);
end $$;

-- 3. Trending: 10 người xem hôm nay thắng 40 người xem 20 ngày trước.
insert into public.drama_daily_plays(drama_id, day, plays, viewers, weighted_viewers)
select id, (now() at time zone 'UTC')::date - case when name = 'recent' then 0 else 20 end,
  1, case when name = 'recent' then 10 else 40 end, case when name = 'recent' then 10 else 40 end
from rank_ids where name in ('recent', 'old-hit');

-- 4. Top: 90/100 người xem tiếp thắng 3/3 (cận dưới Wilson).
create temporary table rank_viewers(id uuid default gen_random_uuid(), drama text, kept boolean);
insert into rank_viewers(drama, kept) select 'top-small', true from generate_series(1, 3);
insert into rank_viewers(drama, kept) select 'top-big', n <= 90 from generate_series(1, 100) n;
insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  select id, id || '@example.invalid', now(), false from rank_viewers;
insert into public.episode_views(user_id, episode_id, drama_id, max_position_seconds, completed)
select v.id, e.id, e.drama_id, 100, true
from rank_viewers v join rank_ids r on r.name = v.drama join public.episodes e on e.drama_id = r.id
where e.episode_number <= case when v.kept then 3 else 1 end;
-- người chỉ xem 10 giây tập 1 không tính là người xem
insert into public.episode_views(user_id, episode_id, drama_id, max_position_seconds, completed)
select (select id from rank_ids where name = 'user'), e.id, e.drama_id, 10, false
from public.episodes e where e.drama_id = (select id from rank_ids where name = 'top-small') and e.episode_number = 1;

select public.refresh_drama_rank_stats();

do $$
declare ch jsonb; ids text[]; g jsonb;
  id_of text;
begin
  assert (select viewers from public.drama_rank_stats where drama_id = (select id from rank_ids where name = 'top-small')) = 3,
    'a 10-second glance is not a viewer';
  assert (select top from public.drama_rank_stats where drama_id = (select id from rank_ids where name = 'top-big'))
       > (select top from public.drama_rank_stats where drama_id = (select id from rank_ids where name = 'top-small')),
    '90/100 retained beats 3/3';
  assert (select top from public.drama_rank_stats where drama_id = (select id from rank_ids where name = 'fresh')) = 0;

  ch := public.get_drama_channel()::jsonb;
  assert ch ? 'trending' and ch ? 'top' and ch ? 'new' and ch ? 'recommend' and ch ? 'loop';
  assert ch->'trending'->0->>'drama_id' = (select id::text from rank_ids where name = 'recent'), 'recent viewers lead trending';
  assert ch->'top'->0->>'drama_id' = (select id::text from rank_ids where name = 'top-big'), 'top by retention';
  assert ch->'new'->0->>'drama_id' = (select id::text from rank_ids where name = 'fresh'), 'new by publish date';
  assert not exists(select 1 from jsonb_array_elements(ch->'recommend') x
    where x->>'drama_id' = (select id::text from rank_ids where name = 'adult')), 'adult hidden by default';

  select array_agg(x->>'drama_id' order by o) into ids
    from jsonb_array_elements(public.get_drama_catalog('trending', null, 0, 60)::jsonb) with ordinality r(x, o);
  assert array_position(ids, (select id::text from rank_ids where name = 'recent'))
       < array_position(ids, (select id::text from rank_ids where name = 'old-hit')), 'catalog trending';
  assert public.get_drama_catalog('top', null, 0, 1)::jsonb->0->>'drama_id'
       = (select id::text from rank_ids where name = 'top-big'), 'catalog top';
  assert public.get_drama_catalog('new', null, 0, 1)::jsonb->0->>'drama_id'
       = (select id::text from rank_ids where name = 'fresh'), 'catalog new';

  -- thẻ của phim đang hot đứng trước thẻ có nhiều phim hơn nhưng không ai xem
  g := public.get_drama_genres(200)::jsonb;
  assert (select o from jsonb_array_elements_text(g) with ordinality r(t, o) where t = 'rank_hot')
       < (select o from jsonb_array_elements_text(g) with ordinality r(t, o) where t = 'rank_common'), 'genres by heat';
  assert jsonb_array_length(g) > 0;

  -- phim liên quan: thẻ hiếm thắng thẻ phổ biến
  select array_agg(x->>'drama_id' order by o) into ids
    from jsonb_array_elements(public.get_related_dramas((select id from rank_ids where name = 'source'), 12)::jsonb)
      with ordinality r(x, o);
  assert ids[1] = (select id::text from rank_ids where name = 'shares-rare'), 'rare shared tag ranks first';
end $$;

-- 5. «Рекомендуем»: khách theo công thức chung, phân trang không trùng; tài khoản: ổn định giữa các lần gọi.
set local role anon;
do $$
declare p1 jsonb; p2 jsonb; all_ jsonb;
begin
  all_ := public.get_recommended_catalog(null, 0, 10)::jsonb;
  p1 := public.get_recommended_catalog(null, 0, 5)::jsonb;
  p2 := public.get_recommended_catalog(null, 5, 5)::jsonb;
  assert p1 || p2 = all_, 'anonymous pages join without gaps or repeats';
  assert not exists(select 1 from jsonb_array_elements(all_) x
    where x->>'drama_id' = (select id::text from rank_ids where name = 'adult'));
  assert (select bool_and('rank_common' = any(array(select jsonb_array_elements_text(x->'tags')))
            or 'Rank_Common' = any(array(select jsonb_array_elements_text(x->'tags'))))
          from jsonb_array_elements(public.get_recommended_catalog('rank_common', 0, 60)::jsonb) x), 'tag filter';
  begin perform public._general_scores(false); raise exception 'internal scores exposed';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

select set_config('request.jwt.claim.sub', (select id::text from rank_ids where name = 'user'), true);
set local role authenticated;
do $$
declare a jsonb; b jsonb; p1 jsonb; p2 jsonb;
begin
  perform public.set_genre_prefs(array['rank_cold']);
  perform public.save_progress((select id from rank_ids where name = 'aged'), 1, 50);
  a := public.get_recommended_catalog(null, 0, 10)::jsonb;
  b := public.get_recommended_catalog(null, 0, 10)::jsonb;
  assert a = b, 'personal order is stable within a day';
  p1 := public.get_recommended_catalog(null, 0, 5)::jsonb;
  p2 := public.get_recommended_catalog(null, 5, 5)::jsonb;
  assert p1 || p2 = a, 'personal pages join without gaps or repeats';
  assert not exists(select 1 from jsonb_array_elements(a) x
    where x->>'drama_id' = (select id::text from rank_ids where name = 'aged')), 'series being watched is left out';
end $$;
reset role;

-- 6. Thẻ từ media-sync được chuẩn hóa như admin.
do $$
declare d uuid;
begin
  perform public.media_sync_upsert(jsonb_build_object('source_key', 'rank-test-sync', 'title', '[TEST rank] sync',
    'tags', jsonb_build_array(' Romance ', 'romance', 'Drama  Club'), 'publish', false,
    'episode', jsonb_build_object('number', 1, 'duration', 60, 'width', 720, 'height', 1280,
      'base_path', 'rank/test', 'video', jsonb_build_object('file', 'v.m3u8'), 'tracks', jsonb_build_array(jsonb_build_object('lang', 'ru', 'file', 'ru.m3u8', 'name', 'Русский',
        'playlist', '#EXTM3U')), 'fingerprint', 'x')));
  select id into d from public.dramas where source_key = 'rank-test-sync';
  assert (select tags from public.dramas where id = d) = array['Romance', 'Drama Club'], 'media-sync tags normalized';
end $$;

-- 7. Giai đoạn 2. Tắt hạng ngẫu nhiên để thứ tự xác định.
insert into public.app_settings(key, value) values ('reco_weights', public._reco_weights() || '{"random":0}')
  on conflict (key) do update set value = excluded.value;
insert into rank_ids(name) values ('cw-a'), ('cw-b'), ('cw-c'), ('cw-d'),
  ('cw-u1'), ('cw-u2'), ('cw-u3'), ('cw-off'), ('cw-me'), ('div-me');
insert into public.dramas(id, title, tags, is_published, age_rating, sort_order, created_at, play_count)
select id, '[TEST rank] ' || name, array['rank_pair'], true, 16, 0, now() - interval '40 days',
  case when name = 'cw-c' then 1000 else 0 end
from rank_ids where name in ('cw-a', 'cw-b', 'cw-c', 'cw-d');
insert into public.episodes(drama_id, episode_number, video_url, duration_seconds)
select id, n, 'https://example.test/rank.mp4', 100
from rank_ids cross join generate_series(1, 4) n where name in ('cw-a', 'cw-b', 'cw-c', 'cw-d');
insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  select id, id || '@example.invalid', now(), false from rank_ids where name like 'cw-%' and name not in ('cw-a', 'cw-b', 'cw-c', 'cw-d')
  union all select id, id || '@example.invalid', now(), false from rank_ids where name = 'div-me';
-- cw-off đã rút đồng ý gợi ý: lịch sử của người này không vào co-watch
insert into public.consents(user_id, consent_type, document_version, granted, source)
  select id, 'recommendations', 'test', false, 'web' from rank_ids where name = 'cw-off';
-- a+b: 3 người (giữ); a+c: 2 người (bỏ, < cowatch_min); a+d: 2 người + cw-off (bỏ)
insert into public.episode_views(user_id, episode_id, drama_id, max_position_seconds, completed)
select u.id, e.id, e.drama_id, 100, true
from (values ('cw-u1', 'cw-a'), ('cw-u2', 'cw-a'), ('cw-u3', 'cw-a'), ('cw-off', 'cw-a'),
             ('cw-u1', 'cw-b'), ('cw-u2', 'cw-b'), ('cw-u3', 'cw-b'),
             ('cw-u1', 'cw-c'), ('cw-u2', 'cw-c'),
             ('cw-u1', 'cw-d'), ('cw-u2', 'cw-d'), ('cw-off', 'cw-d')) x(u, d)
  join rank_ids u on u.name = x.u join rank_ids dr on dr.name = x.d
  join public.episodes e on e.drama_id = dr.id and e.episode_number = 1;
-- cw-me đã xem hết cw-a
insert into public.episode_views(user_id, episode_id, drama_id, max_position_seconds, completed)
select (select id from rank_ids where name = 'cw-me'), e.id, e.drama_id, 100, true
from public.episodes e where e.drama_id = (select id from rank_ids where name = 'cw-a');
select public.refresh_drama_cowatch();

do $$
declare
  va uuid := (select id from rank_ids where name = 'cw-a'); vb uuid := (select id from rank_ids where name = 'cw-b');
  vc uuid := (select id from rank_ids where name = 'cw-c'); vd uuid := (select id from rank_ids where name = 'cw-d');
  ids uuid[]; sb float8; sc float8;
begin
  assert (select cooc from public.drama_cowatch where drama_cowatch.a = va and drama_cowatch.b = vb) = 3,
    'three shared viewers make a pair';
  assert (select jaccard from public.drama_cowatch where drama_cowatch.a = va and drama_cowatch.b = vb) = 0.75,
    'jaccard 3 / (4 + 3 - 3)';
  assert not exists(select 1 from public.drama_cowatch where drama_cowatch.a = va and drama_cowatch.b = vc), 'pairs under cowatch_min dropped';
  assert not exists(select 1 from public.drama_cowatch where drama_cowatch.a = va and drama_cowatch.b = vd),
    'users who withdrew recommendation consent are left out';

  -- phim liên quan: cùng thẻ, cw-c nhiều lượt xem hơn nhưng cw-b được xem cùng
  select array_agg((x->>'drama_id')::uuid order by o) into ids
    from jsonb_array_elements(public.get_related_dramas(va, 12)::jsonb) with ordinality r(x, o);
  assert ids[1] = vb, 'co-watched title leads related';
  assert ids[2] = vc, 'tags and play count still order the rest';

  -- điểm cá nhân: hạng co-watch đưa cw-b lên trên cw-c
  perform set_config('request.jwt.claim.sub', (select id::text from rank_ids where name = 'cw-me'), true);
  perform public.set_genre_prefs(array['rank_pair']);
  select score into sb from public._reco_candidates(false, false, '{}', 'test') where id = vb;
  select score into sc from public._reco_candidates(false, false, '{}', 'test') where id = vc;
  assert abs(sb - sc - 0.20) < 1e-9, format('cowatch adds its weight (%s vs %s)', sb, sc);
  perform set_config('request.jwt.claim.sub', '', true);
end $$;

-- Đa dạng mềm + khám phá. div-me thích rank_common (9 phim cùng điểm 0.557; recent 0.307 nhờ lượt xem).
do $$
declare ids uuid[]; tags text[]; fresh uuid := (select id from rank_ids where name = 'fresh');
begin
  assert (select ucb from public._reco_explore() where drama_id = fresh) = 1e6, 'unseen new title explored first';
  assert not exists(select 1 from public._reco_explore() where drama_id = (select id from rank_ids where name = 'aged')),
    'only titles published within explore_days';
  perform set_config('request.jwt.claim.sub', (select id::text from rank_ids where name = 'div-me'), true);
  perform public.set_genre_prefs(array['rank_common']);
  select array_agg((x->>'drama_id')::uuid order by o), array_agg(lower(x->'tags'->>0) order by o) into ids, tags
    from jsonb_array_elements(public.get_for_you(10)::jsonb) with ordinality r(x, o);
  assert tags[1] = 'rank_common' and tags[2] = 'rank_common', format('strong taste may repeat a genre: %s', tags);
  assert ids[3] = fresh, format('slot 3 explores the new title: %s', tags);
  assert ids[4] = (select id from rank_ids where name = 'recent'), format('third repeat decays below another genre: %s', tags);
  assert tags[5] <> 'rank_common', 'slot 5 goes outside the top tags';

  -- phản hồi tổng hợp: 4 người thấy, 1 người mở → UCB hữu hạn
  insert into public.feed_signals(user_id, drama_id, shown_count, open_count)
    select id, fresh, 1, case when name = 'cw-u1' then 1 else 0 end from rank_ids where name in ('cw-u1', 'cw-u2', 'cw-u3', 'cw-me');
  assert (select ucb from public._reco_explore() where drama_id = fresh) between 0.25 and 2, 'open rate + exploration bonus';
  perform set_config('request.jwt.claim.sub', '', true);
end $$;

set local role anon;
do $$
begin
  begin perform public._reco_explore(); raise exception 'explore exposed';
  exception when insufficient_privilege then null; end;
  begin perform public.refresh_drama_cowatch(); raise exception 'cowatch refresh exposed';
  exception when insufficient_privilege then null; end;
  begin perform 1 from public.drama_cowatch; raise exception 'cowatch table exposed';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

explain (analyze, buffers) select public.refresh_drama_cowatch();
explain (analyze, buffers) select public.refresh_drama_rank_stats();

-- PostgREST nạp pg-safeupdate: tính lại phải chạy được khi DELETE/UPDATE thiếu WHERE bị chặn
-- (để cuối file: load không gỡ được trong phiên).
load 'safeupdate';
select public.refresh_drama_rank_stats(), public.refresh_drama_cowatch();
rollback;
\echo PASS: publish date, distinct viewers (guests weighted, no guest history), decayed trending, Wilson top, publish-date new, genre heat, IDF related, recommended paging (anon + personal), media-sync tags, co-watch (consent, min pairs, related, personal), soft diversity, new-title exploration; all fixtures rolled back.
