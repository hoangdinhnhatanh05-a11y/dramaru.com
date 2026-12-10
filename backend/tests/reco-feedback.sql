\set ON_ERROR_STOP on
begin;

-- Isolate test catalog inside rolled-back transaction.
update public.dramas set is_published = false;

create temporary table fb_ids(name text primary key, id uuid default gen_random_uuid());
insert into fb_ids(name) values
  ('u1'), ('u2'), ('u3'), ('u4'), ('guest'),
  ('fresh'),
  ('r1'), ('r2'), ('r3'), ('r4'),
  ('a1'), ('a2'), ('a3'),
  ('c1'), ('c2'),
  ('skip_old'), ('skip_new');

insert into auth.users(id, email, email_confirmed_at, is_anonymous)
select id, id || '@example.invalid', now(), false
from fb_ids where name in ('u1', 'u2', 'u3', 'u4');

insert into auth.users(id, is_anonymous)
select id, true from fb_ids where name = 'guest';

insert into public.dramas(id, title, tags, is_published, age_rating, free_episodes, sort_order, published_at, created_at)
select id, '[TEST fb] ' || name,
  case
    when name in ('r1', 'r2', 'r3', 'r4') then array['Романтика']
    when name in ('a1', 'a2', 'a3') then array['Боевик']
    when name in ('c1', 'c2') then array['Комедия']
    when name = 'fresh' then array['Фэнтези']
    else array['Драма']
  end,
  true, 16, 3,
  case name
    when 'a1' then 1 when 'a2' then 2 when 'a3' then 3
    when 'r1' then 10 when 'r2' then 11 when 'r3' then 12 when 'r4' then 13
    when 'c1' then 20 when 'c2' then 21
    when 'skip_old' then 30 when 'skip_new' then 31
    else 99
  end,
  case
    when name = 'fresh' then now() - interval '2 days'
    when name in ('a1', 'a2', 'a3') then now() - interval '15 days'
    else now() - interval '40 days'
  end,
  case
    when name = 'fresh' then now() - interval '2 days'
    when name in ('a1', 'a2', 'a3') then now() - interval '15 days'
    else now() - interval '40 days'
  end
from fb_ids where name not in ('u1', 'u2', 'u3', 'u4', 'guest');

insert into public.episodes(drama_id, episode_number, video_url, duration_seconds)
select id, ep, 'https://example.test/fb.mp4', 90
from fb_ids cross join generate_series(1, 4) ep
where name not in ('u1', 'u2', 'u3', 'u4', 'guest');

grant select on fb_ids to authenticated, anon;

-- 2. Index feed_signals_drama_idx exists.
do $$
begin
  assert exists(
    select 1 from pg_indexes
    where schemaname = 'public' and tablename = 'feed_signals' and indexname = 'feed_signals_drama_idx'
  ), 'feed_signals_drama_idx must exist';
end $$;

-- 9. Per-key bounds: affinity_half_life_days=30 survives (not clamped to 10); explore_every=-1 -> 0; explore_days=14 survives.
do $$
declare w jsonb;
begin
  w := public._reco_weights();
  assert (w->>'affinity_half_life_days')::numeric = 30, format('affinity_half_life_days expected 30, got %s', w->>'affinity_half_life_days');
  assert (w->>'explore_days')::numeric = 14, format('explore_days expected 14, got %s', w->>'explore_days');
  update public.app_settings set value = value || '{"explore_every": -1, "affinity_half_life_days": 30}'::jsonb where key = 'reco_weights';
  w := public._reco_weights();
  assert (w->>'explore_every')::numeric = 0, format('explore_every=-1 should clamp to 0, got %s', w->>'explore_every');
  assert (w->>'affinity_half_life_days')::numeric = 30, 'affinity_half_life_days=30 should not clamp to 10';
  update public.app_settings set value = value || '{"explore_every": 5}'::jsonb where key = 'reco_weights';
end $$;

-- 1. explore_every = 1, 2, 3, 5 put the fresh title at expected positions (1, 2, 3, 3).
do $$
declare
  fresh uuid := (select id from fb_ids where name = 'fresh');
  u1 uuid := (select id from fb_ids where name = 'u1');
  v_every int;
  v_expected int;
  v_ids uuid[];
begin
  perform set_config('request.jwt.claim.sub', u1::text, true);
  foreach v_every in array array[1, 2, 3, 5] loop
    update public.app_settings set value = value || jsonb_build_object('explore_every', v_every, 'random_every', 0)
    where key = 'reco_weights';
    execute 'set local role authenticated';
    select array_agg((x->>'drama_id')::uuid order by ord)
      into v_ids
    from jsonb_array_elements(public.get_for_you(10)::jsonb) with ordinality as t(x, ord);
    execute 'reset role';
    v_expected := least(3, v_every);
    assert v_ids[v_expected] = fresh,
      format('explore_every=%s: expected fresh at pos %s, got ids=%s', v_every, v_expected, v_ids);
  end loop;
  update public.app_settings set value = value || '{"explore_every": 5, "random_every": 20}'::jsonb where key = 'reco_weights';
  delete from public.reco_impressions where user_id = u1;
end $$;

-- 5. Two 6-second previews keep cold mode (get_for_you matches another cold user).
do $$
declare
  u1 uuid := (select id from fb_ids where name = 'u1');
  u2 uuid := (select id from fb_ids where name = 'u2');
  r1 uuid := (select id from fb_ids where name = 'r1');
  r2 uuid := (select id from fb_ids where name = 'r2');
  res1 jsonb;
  res2 jsonb;
begin
  update public.app_settings set value = value || '{"random_every": 0}'::jsonb where key = 'reco_weights';
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u1::text, true);
  perform public.record_feed_view(r1, 6);
  perform public.record_feed_view(r2, 6);
  res1 := public.get_for_you(20)::jsonb;

  perform set_config('request.jwt.claim.sub', u2::text, true);
  res2 := public.get_for_you(20)::jsonb;
  execute 'reset role';

  assert res1 = res2, 'two 6-second previews must keep cold-start ordering identical to another cold user';
  delete from public.episode_views where user_id = u1;
  delete from public.reco_impressions where user_id in (u1, u2);
  update public.app_settings set value = value || '{"random_every": 20}'::jsonb where key = 'reco_weights';
end $$;

-- 3. hide signal: sets hidden_at without changing counters, excludes from feed/for_you/recommended_catalog,
--    and lowers same-main-tag sibling in get_for_you.
do $$
declare
  u1 uuid := (select id from fb_ids where name = 'u1');
  r1 uuid := (select id from fb_ids where name = 'r1');
  r2 uuid := (select id from fb_ids where name = 'r2');
  r3 uuid := (select id from fb_ids where name = 'r3');
  a1 uuid := (select id from fb_ids where name = 'a1');
  before_pos int;
  after_pos int;
  feed_res jsonb;
  fy_res jsonb;
  cat_res jsonb;
begin
  -- Make random=0 and explore/random_every=0 for deterministic ranking check.
  update public.app_settings set value = value || '{"random": 0, "explore_every": 0, "random_every": 0}'::jsonb
  where key = 'reco_weights';

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u1::text, true);
  -- Give u1 mild romance + action prefs so romance sibling r2 starts high, then hiding r1 & r3 pushes romance down.
  perform public.set_genre_prefs(array['Романтика', 'Боевик']);
  perform public.record_feed_signals(jsonb_build_array(
    jsonb_build_object('drama_id', r1, 'kind', 'shown'),
    jsonb_build_object('drama_id', r1, 'kind', 'open')
  ));
  -- Ensure r2 ranks before hiding r1 & r3
  select ord into before_pos
  from jsonb_array_elements(public.get_for_you(50)::jsonb) with ordinality as t(x, ord)
  where (x->>'drama_id')::uuid = r2;

  -- Now hide r1 and r3 (same main tag Романтика)
  perform public.record_feed_signals(jsonb_build_array(
    jsonb_build_object('drama_id', r1, 'kind', 'hide'),
    jsonb_build_object('drama_id', r3, 'kind', 'hide')
  ));
  execute 'reset role';

  assert (select hidden_at is not null and shown_count = 1 and open_count = 1 and skip_count = 0
          from public.feed_signals where user_id = u1 and drama_id = r1),
    'hide must set hidden_at and leave counters unchanged';

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u1::text, true);
  feed_res := public.get_personal_feed('{}', 50)::jsonb;
  fy_res := public.get_for_you(50)::jsonb;
  cat_res := public.get_recommended_catalog(null, 0, 50, false)::jsonb;
  execute 'reset role';

  assert not exists(select 1 from jsonb_array_elements(feed_res) x where (x->'drama_meta'->>'drama_id')::uuid = r1),
    'hidden drama must be excluded from get_personal_feed';
  assert not exists(select 1 from jsonb_array_elements(fy_res) x where (x->>'drama_id')::uuid = r1),
    'hidden drama must be excluded from get_for_you';
  assert not exists(select 1 from jsonb_array_elements(cat_res) x where (x->>'drama_id')::uuid = r1),
    'hidden drama must be excluded from get_recommended_catalog';

  select ord into after_pos
  from jsonb_array_elements(fy_res) with ordinality as t(x, ord)
  where (x->>'drama_id')::uuid = r2;

  assert after_pos > before_pos,
    format('same-tag sibling r2 should drop after hiding romance dramas: before=%s after=%s', before_pos, after_pos);

  -- Clean up u1 state
  delete from public.feed_signals where user_id = u1;
  delete from public.user_genre_prefs where user_id = u1;
  delete from public.reco_impressions where user_id = u1;
  update public.app_settings set value = value || '{"random": 0.10, "explore_every": 5, "random_every": 20}'::jsonb
  where key = 'reco_weights';
end $$;

-- 4. A skip with last_skip_at older than skip_window_days no longer forces tier 2.
do $$
declare
  u2 uuid := (select id from fb_ids where name = 'u2');
  s_old uuid := (select id from fb_ids where name = 'skip_old');
  s_new uuid := (select id from fb_ids where name = 'skip_new');
  t_old int;
  t_new int;
begin
  insert into public.feed_signals(user_id, drama_id, shown_count, last_shown_at, skip_count, last_skip_at)
  values
    (u2, s_old, 1, now() - interval '30 days', 1, now() - interval '30 days'),
    (u2, s_new, 1, now() - interval '1 day', 1, now() - interval '1 day');

  perform set_config('request.jwt.claim.sub', u2::text, true);
  select tier into t_old from public._reco_candidates(false, true, '{}', 'seed') where id = s_old;
  select tier into t_new from public._reco_candidates(false, true, '{}', 'seed') where id = s_new;

  assert t_old = 1, format('expired single skip should be tier 1 (shown), got %s', t_old);
  assert t_new = 2, format('recent single skip should be tier 2, got %s', t_new);

  delete from public.feed_signals where user_id = u2;
end $$;

-- 6. continued (ep > 1 progress) and unlocked points raise affinity for the drama's tags.
do $$
declare
  u3 uuid := (select id from fb_ids where name = 'u3');
  u4 uuid := (select id from fb_ids where name = 'u4');
  c1 uuid := (select id from fb_ids where name = 'c1');
  c2 uuid := (select id from fb_ids where name = 'c2');
  r1 uuid := (select id from fb_ids where name = 'r1');
  r2 uuid := (select id from fb_ids where name = 'r2');
  ep2_c1 uuid;
  ep3_r1 uuid;
  top_u3 uuid;
  top_u4 uuid;
begin
  update public.app_settings set value = value || '{"random": 0, "explore_every": 0, "random_every": 0}'::jsonb
  where key = 'reco_weights';

  -- u3 continues episode 2 of c1 (Комедия) + finishes another comedy? Wait: 2 engaged dramas -> personal mode!
  -- Give u3 genre pref for Боевик? Better: give u3 ep2 progress on c1 + favorite c1, or ep2 progress on c1 and skip a1.
  select id into ep2_c1 from public.episodes where drama_id = c1 and episode_number = 2;
  select id into ep3_r1 from public.episodes where drama_id = r1 and episode_number = 3;

  -- For u3: continue ep 2 on c1 (Комедия) + ep1 completed on c1 + skip a1 (Боевик) -> c2 (Комедия) should top get_for_you.
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u3::text, true);
  perform public.save_progress(c1, 2, 10);
  perform public.record_feed_signals(jsonb_build_array(
    jsonb_build_object('drama_id', (select id from fb_ids where name = 'a1'), 'kind', 'shown'),
    jsonb_build_object('drama_id', (select id from fb_ids where name = 'a1'), 'kind', 'skip'),
    jsonb_build_object('drama_id', c1, 'kind', 'open')
  ));
  top_u3 := (public.get_for_you(1)::jsonb->0->>'drama_id')::uuid;
  execute 'reset role';
  assert top_u3 = c2, format('continued ep>1 on c1 should lift comedy sibling c2 to top, got %s', top_u3);

  -- For u4: unlock ep3 of r1 (Романтика) + unlock ep3 of r3 (Романтика) -> personal mode via unlocks alone, r2/r4 tops get_for_you!
  insert into public.unlocks(user_id, episode_id) values
    (u4, ep3_r1),
    (u4, (select id from public.episodes where drama_id = (select id from fb_ids where name = 'r3') and episode_number = 3));

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u4::text, true);
  top_u4 := (public.get_for_you(1)::jsonb->0->>'drama_id')::uuid;
  execute 'reset role';
  assert top_u4 in (r1, r2, (select id from fb_ids where name = 'r3'), (select id from fb_ids where name = 'r4')),
    format('unlocks on romance dramas should lift romance to top, got %s', top_u4);

  delete from public.reco_impressions where user_id in (u3, u4);
  update public.app_settings set value = value || '{"random": 0.10, "explore_every": 5, "random_every": 20}'::jsonb
  where key = 'reco_weights';
end $$;

-- 7 & 8. Impressions logging, positions, request_id, random_every slot='random', consent withdrawal purge,
--        anonymous guest skips logging, prune_reco_impressions, and RLS/grant protection.
do $$
declare
  u1 uuid := (select id from fb_ids where name = 'u1');
  guest uuid := (select id from fb_ids where name = 'guest');
  feed_res jsonb;
  fy_res jsonb;
  n_feed int;
  n_fy int;
  pruned int;
begin
  delete from public.reco_impressions where user_id in (u1, guest);
  update public.app_settings set value = value || '{"explore_every": 5, "random_every": 2}'::jsonb where key = 'reco_weights';

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u1::text, true);
  feed_res := public.get_personal_feed('{}', 5)::jsonb;
  fy_res := public.get_for_you(5)::jsonb;
  -- Authenticated must not be able to select reco_impressions directly.
  begin
    perform 1 from public.reco_impressions;
    raise exception 'authenticated should not read reco_impressions';
  exception when insufficient_privilege then null;
  end;
  execute 'reset role';

  n_feed := jsonb_array_length(feed_res);
  n_fy := jsonb_array_length(fy_res);
  assert n_feed = 5 and n_fy = 5, format('expected 5 feed and 5 for_you items, got %s and %s', n_feed, n_fy);

  assert (select count(*) = 5 and count(distinct request_id) = 1
          and array_agg(position order by position) = array[1,2,3,4,5]::smallint[]
          and bool_and(algo = 'reco-v3')
          from public.reco_impressions where user_id = u1 and surface = 'feed'),
    'feed impressions must log positions 1..5, one request_id, algo=reco-v3';

  assert (select slot from public.reco_impressions where user_id = u1 and surface = 'feed' and position = 2) = 'random',
    'with random_every=2 and explore_every=5, slot 2 must be logged as random';

  assert (select count(*) = 5 and count(distinct request_id) = 1
          from public.reco_impressions where user_id = u1 and surface = 'for_you'),
    'for_you impressions must log 5 rows with one request_id';

  -- Age 3 rows older than retention (90d) and verify prune_reco_impressions removes only them.
  update public.reco_impressions
  set created_at = now() - interval '120 days'
  where user_id = u1 and surface = 'for_you' and position <= 3;

  pruned := public.prune_reco_impressions();
  assert pruned = 3, format('expected prune_reco_impressions to delete 3 rows, got %s', pruned);
  assert (select count(*) from public.reco_impressions where user_id = u1) = 7,
    'expected 7 recent impressions remaining after prune';

  -- Withdraw recommendations consent -> existing impressions purged and new calls log nothing.
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u1::text, true);
  perform public.record_consent('recommendations', 'v1', 'android', false);
  execute 'reset role';

  assert not exists(select 1 from public.reco_impressions where user_id = u1),
    'consent withdrawal must purge existing reco_impressions';

  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', u1::text, true);
  perform public.get_personal_feed('{}', 5);
  perform public.get_for_you(5);
  execute 'reset role';

  assert not exists(select 1 from public.reco_impressions where user_id = u1),
    'user with withdrawn consent must log no impressions';

  -- Anonymous guest logs nothing.
  execute 'set local role authenticated';
  perform set_config('request.jwt.claim.sub', guest::text, true);
  perform public.get_personal_feed('{}', 5);
  perform public.get_for_you(5);
  execute 'reset role';

  assert not exists(select 1 from public.reco_impressions where user_id = guest),
    'anonymous guest must log no impressions';
end $$;

rollback;
\echo PASS: explore_every 1/2/3/5, feed_signals_drama_idx, hide signal + sibling drop, skip decay, cold-start preview guard, continued/unlocked affinity, impressions + random_every + consent purge + prune + RLS, and per-key bounds; fixtures rolled back.
