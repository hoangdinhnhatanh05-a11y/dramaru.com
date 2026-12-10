\set ON_ERROR_STOP on
begin;

-- Optional weight override for ablation runs (applied only inside this rolled-back tx).
update public.app_settings
set value = value || (:'reco_weights_override')::jsonb
where key = 'reco_weights'
  and :'reco_weights_override' <> '{}';

-- Isolate synthetic catalog inside transaction.
update public.dramas set is_published = false;

create temporary table eval_genres(
  gidx int primary key,
  tag text not null
);
insert into eval_genres(gidx, tag) values
  (0, 'Романтика'),
  (1, 'Боевик'),
  (2, 'Комедия'),
  (3, 'Драма'),
  (4, 'Триллер'),
  (5, 'Фэнтези'),
  (6, 'Мистика'),
  (7, 'Месть'),
  (8, 'Миллиардер'),
  (9, 'Семья'),
  (10, 'Школа'),
  (11, 'Исторический');

create temporary table eval_dramas(
  idx int primary key,
  id uuid unique not null,
  main_g int not null,
  second_g int not null,
  main_tag text not null,
  quality double precision not null,
  age_days double precision not null
);

create temporary table eval_ep1(
  drama_id uuid primary key,
  ep1_id uuid not null
);

create temporary table eval_users(
  idx int primary key,
  id uuid unique not null,
  fav1 int not null,
  fav2 int not null,
  fav1_tag text not null,
  onboarded boolean not null
);

create temporary table eval_served(
  user_id uuid not null,
  drama_id uuid not null,
  round int not null,
  pos int not null,
  liked boolean not null,
  p_like double precision not null,
  main_tag text not null,
  age_days double precision not null,
  kind text not null
);

create temporary table eval_hidden(
  user_id uuid not null,
  drama_id uuid not null,
  primary key(user_id, drama_id)
);

create temporary table eval_skipped(
  user_id uuid not null,
  drama_id uuid not null,
  primary key(user_id, drama_id)
);

create temporary table eval_timings(
  kind text not null,
  ms double precision not null
);

create temporary table eval_pop_rank(
  drama_id uuid primary key,
  plays bigint not null,
  rk int not null
);

-- Deterministic user preference functions.
create or replace function pg_temp.p_like(p_uid uuid, p_did uuid)
returns double precision language sql stable as $$
  select least(
    0.95::float8,
    0.03::float8
    + 0.55::float8 * (
        case
          when d.main_g in (u.fav1, u.fav2) then 1.0
          when d.second_g in (u.fav1, u.fav2) then 0.5
          else 0.0
        end
      )
    + 0.25::float8 * d.quality
  )
  from eval_users u
  join eval_dramas d on d.id = p_did
  where u.id = p_uid
$$;

create or replace function pg_temp.likes(p_uid uuid, p_did uuid)
returns boolean language sql stable as $$
  select (abs(hashtextextended(p_uid::text || p_did::text, 7)) % 10000) / 10000.0
         < pg_temp.p_like(p_uid, p_did)
$$;

create or replace function pg_temp.hides(p_uid uuid, p_did uuid)
returns boolean language sql stable as $$
  select (abs(hashtextextended(p_uid::text || p_did::text, 11)) % 10000) / 10000.0 < 0.15
$$;

-- Build synthetic world deterministically.
do $$
declare
  i int;
  v_id uuid;
  v_m int;
  v_s int;
  v_q float8;
  v_age float8;
  v_pub timestamptz;
  v_sort int;
  v_mtag text;
  v_stag text;
  v_f1 int;
  v_f2 int;
  v_f1tag text;
begin
  perform setseed(0.42);

  for i in 0..399 loop
    v_id := md5('eval-drama-' || i::text)::uuid;
    v_m := least(11, floor(power(random(), 1.4) * 12)::int);
    v_s := (v_m + 1 + floor(random() * 11)::int) % 12;
    v_q := power(random(), 2);
    if i < 40 then
      v_age := random() * 13.0;
    else
      v_age := 14.0 + random() * 166.0;
    end if;
    v_pub := now() - make_interval(secs => v_age * 86400.0);
    v_sort := floor(random() * 10000)::int;
    select tag into v_mtag from eval_genres where gidx = v_m;
    select tag into v_stag from eval_genres where gidx = v_s;

    insert into eval_dramas(idx, id, main_g, second_g, main_tag, quality, age_days)
      values (i, v_id, v_m, v_s, v_mtag, v_q, v_age);

    insert into public.dramas(
      id, title, tags, is_published, age_rating, free_episodes, sort_order, published_at, created_at
    ) values (
      v_id, '[EVAL] ' || i::text, array[v_mtag, v_stag], true, 16, 3, v_sort, v_pub, v_pub
    );

    insert into public.episodes(drama_id, episode_number, video_url, duration_seconds)
    select v_id, ep, 'https://example.test/eval-' || i::text || '-' || ep::text || '.mp4', 90
    from generate_series(1, 6) ep;

    insert into eval_ep1(drama_id, ep1_id)
    select v_id, id from public.episodes where drama_id = v_id and episode_number = 1;
  end loop;

  for i in 0..299 loop
    v_id := md5('eval-user-' || i::text)::uuid;
    v_f1 := floor(random() * 12)::int;
    v_f2 := (v_f1 + 1 + floor(random() * 11)::int) % 12;
    select tag into v_f1tag from eval_genres where gidx = v_f1;

    insert into eval_users(idx, id, fav1, fav2, fav1_tag, onboarded)
      values (i, v_id, v_f1, v_f2, v_f1tag, (i % 10) < 3);

    insert into auth.users(id, email, email_confirmed_at, is_anonymous)
      values (v_id, v_id::text || '@example.invalid', now(), false);
  end loop;
end $$;

grant select on eval_genres, eval_dramas, eval_ep1, eval_users to authenticated;
grant all on eval_served, eval_hidden, eval_skipped, eval_timings to authenticated;
grant execute on function pg_temp.p_like(uuid, uuid), pg_temp.likes(uuid, uuid), pg_temp.hides(uuid, uuid) to authenticated;

-- Warm-up: 300 users sample 8 dramas each; 30% also set genre prefs.
set local role authenticated;
do $$
declare
  u record;
  d record;
  v_events jsonb;
  v_liked boolean;
begin
  for u in select * from eval_users order by idx loop
    perform set_config('request.jwt.claim.sub', u.id::text, true);
    if u.onboarded then
      perform public.set_genre_prefs(array[u.fav1_tag]);
    end if;
    v_events := '[]'::jsonb;
    for d in
      select ed.id, ep.ep1_id
      from (select * from eval_dramas order by idx) ed
      join eval_ep1 ep on ep.drama_id = ed.id
      order by -ln(greatest(random(), 1e-9)) / (0.2 + ed.quality), ed.idx
      limit 8
    loop
      v_liked := pg_temp.likes(u.id, d.id);
      if v_liked then
        v_events := v_events || jsonb_build_array(
          jsonb_build_object('drama_id', d.id, 'kind', 'shown'),
          jsonb_build_object('drama_id', d.id, 'kind', 'open')
        );
        perform public.save_progress(d.id, 6, 90);
        perform public.record_play(d.ep1_id);
      else
        v_events := v_events || jsonb_build_array(
          jsonb_build_object('drama_id', d.id, 'kind', 'shown'),
          jsonb_build_object('drama_id', d.id, 'kind', 'skip')
        );
        insert into eval_skipped(user_id, drama_id) values (u.id, d.id) on conflict do nothing;
      end if;
    end loop;
    perform public.record_feed_signals(v_events);
  end loop;
end $$;
reset role;

do $$
begin
  perform public.refresh_drama_rank_stats();
  perform public.refresh_drama_cowatch();
end $$;

-- Record popularity rank after warm-up (for long-tail metric).
insert into eval_pop_rank(drama_id, plays, rk)
select d.id, coalesce(sum(p.plays), 0) as plays,
  row_number() over (order by coalesce(sum(p.plays), 0) desc, d.idx) as rk
from eval_dramas d
left join public.drama_daily_plays p on p.drama_id = d.id
group by d.id, d.idx;

-- Evaluation: 120 users (idx < 120) x 4 rounds of get_personal_feed(served_so_far, 10).
do $$
declare
  r int;
  u record;
  v_excl uuid[];
  v_t0 timestamptz;
  v_t1 timestamptz;
  v_feed jsonb;
  v_item jsonb;
  v_pos int;
  v_did uuid;
  v_ep1 uuid;
  v_mtag text;
  v_age float8;
  v_pl float8;
  v_liked boolean;
  v_events jsonb;
begin
  for r in 1..4 loop
    execute 'set local role authenticated';
    for u in select * from eval_users where idx < 120 order by idx loop
      perform set_config('request.jwt.claim.sub', u.id::text, true);
      select coalesce(array_agg(drama_id), '{}') into v_excl
      from eval_served where user_id = u.id and kind = 'feed';

      v_t0 := clock_timestamp();
      v_feed := public.get_personal_feed(v_excl, 10)::jsonb;
      v_t1 := clock_timestamp();
      insert into eval_timings(kind, ms)
        values ('feed', extract(epoch from (v_t1 - v_t0)) * 1000.0);

      v_events := '[]'::jsonb;
      v_pos := 0;
      for v_item in select value from jsonb_array_elements(v_feed) loop
        v_pos := v_pos + 1;
        v_did := (v_item->'drama_meta'->>'drama_id')::uuid;
        select ed.main_tag, ed.age_days, ep.ep1_id
          into v_mtag, v_age, v_ep1
        from eval_dramas ed join eval_ep1 ep on ep.drama_id = ed.id
        where ed.id = v_did;

        v_pl := pg_temp.p_like(u.id, v_did);
        v_liked := pg_temp.likes(u.id, v_did);

        insert into eval_served(user_id, drama_id, round, pos, liked, p_like, main_tag, age_days, kind)
          values (u.id, v_did, r, v_pos, v_liked, v_pl, v_mtag, v_age, 'feed');

        v_events := v_events || jsonb_build_array(
          jsonb_build_object('drama_id', v_did, 'kind', 'shown')
        );
        if v_liked then
          v_events := v_events || jsonb_build_array(
            jsonb_build_object('drama_id', v_did, 'kind', 'open')
          );
          perform public.save_progress(v_did, 1, 90);
          perform public.record_play(v_ep1);
        else
          v_events := v_events || jsonb_build_array(
            jsonb_build_object('drama_id', v_did, 'kind', 'skip')
          );
          insert into eval_skipped(user_id, drama_id) values (u.id, v_did) on conflict do nothing;
          if pg_temp.hides(u.id, v_did) then
            v_events := v_events || jsonb_build_array(
              jsonb_build_object('drama_id', v_did, 'kind', 'hide')
            );
            insert into eval_hidden(user_id, drama_id) values (u.id, v_did) on conflict do nothing;
          end if;
        end if;
      end loop;
      if jsonb_array_length(v_events) > 0 then
        perform public.record_feed_signals(v_events);
      end if;
    end loop;
    execute 'reset role';
    perform public.refresh_drama_cowatch();
    perform public.refresh_drama_rank_stats();
  end loop;
end $$;

-- New session (session2) + For You for the 120 eval users.
set local role authenticated;
do $$
declare
  u record;
  v_t0 timestamptz;
  v_t1 timestamptz;
  v_feed jsonb;
  v_fy jsonb;
  v_item jsonb;
  v_pos int;
  v_did uuid;
  v_mtag text;
  v_age float8;
  v_pl float8;
  v_liked boolean;
begin
  for u in select * from eval_users where idx < 120 order by idx loop
    perform set_config('request.jwt.claim.sub', u.id::text, true);

    v_feed := public.get_personal_feed('{}', 20)::jsonb;
    v_pos := 0;
    for v_item in select value from jsonb_array_elements(v_feed) loop
      v_pos := v_pos + 1;
      v_did := (v_item->'drama_meta'->>'drama_id')::uuid;
      select main_tag, age_days into v_mtag, v_age from eval_dramas where id = v_did;
      v_pl := pg_temp.p_like(u.id, v_did);
      v_liked := pg_temp.likes(u.id, v_did);
      insert into eval_served(user_id, drama_id, round, pos, liked, p_like, main_tag, age_days, kind)
        values (u.id, v_did, 0, v_pos, v_liked, v_pl, v_mtag, v_age, 'session2');
    end loop;

    v_t0 := clock_timestamp();
    v_fy := public.get_for_you(20)::jsonb;
    v_t1 := clock_timestamp();
    insert into eval_timings(kind, ms)
      values ('foryou', extract(epoch from (v_t1 - v_t0)) * 1000.0);

    v_pos := 0;
    for v_item in select value from jsonb_array_elements(v_fy) loop
      v_pos := v_pos + 1;
      v_did := (v_item->>'drama_id')::uuid;
      select main_tag, age_days into v_mtag, v_age from eval_dramas where id = v_did;
      v_pl := pg_temp.p_like(u.id, v_did);
      v_liked := pg_temp.likes(u.id, v_did);
      insert into eval_served(user_id, drama_id, round, pos, liked, p_like, main_tag, age_days, kind)
        values (u.id, v_did, 0, v_pos, v_liked, v_pl, v_mtag, v_age, 'foryou');
    end loop;

    -- Seen-only pass: exclude every unseen drama so only previously served items remain in tiers 1-2.
    -- Simulates a heavy viewer who has exhausted the catalog and directly tests hidden reappearance.
    v_feed := public.get_personal_feed(
      (select coalesce(array_agg(ed.id order by ed.idx), '{}')
       from eval_dramas ed
       where not exists (
         select 1 from eval_served es
         where es.user_id = u.id and es.kind = 'feed' and es.drama_id = ed.id
       )),
      20
    )::jsonb;
    v_pos := 0;
    for v_item in select value from jsonb_array_elements(v_feed) loop
      v_pos := v_pos + 1;
      v_did := (v_item->'drama_meta'->>'drama_id')::uuid;
      select main_tag, age_days into v_mtag, v_age from eval_dramas where id = v_did;
      v_pl := pg_temp.p_like(u.id, v_did);
      v_liked := pg_temp.likes(u.id, v_did);
      insert into eval_served(user_id, drama_id, round, pos, liked, p_like, main_tag, age_days, kind)
        values (u.id, v_did, 0, v_pos, v_liked, v_pl, v_mtag, v_age, 'seen_only');
    end loop;
  end loop;
end $$;
reset role;

-- Scale latency test: add 4,000 extra registered users + 120,000 feed_signals rows.
do $$
declare
  u record;
  k int;
  v_t0 timestamptz;
  v_t1 timestamptz;
begin
  insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  select md5('eval-scale-user-' || g::text)::uuid,
         md5('eval-scale-user-' || g::text) || '@example.invalid',
         now(), false
  from generate_series(1, 4000) g;

  insert into public.feed_signals(user_id, drama_id, shown_count, last_shown_at, open_count, last_open_at)
  select
    md5('eval-scale-user-' || g::text)::uuid,
    ed.id,
    1,
    now() - interval '2 days',
    case when ((g * 31 + s * 17) % 5) = 0 then 1 else 0 end,
    case when ((g * 31 + s * 17) % 5) = 0 then now() - interval '2 days' else null end
  from generate_series(1, 4000) g
  cross join generate_series(0, 29) s
  join eval_dramas ed on ed.idx = ((g * 37 + s * 13) % 400)
  on conflict (user_id, drama_id) do nothing;

  analyze public.feed_signals;

  execute 'set local role authenticated';
  for k in 1..3 loop
    for u in select * from eval_users where idx < 10 order by idx loop
      perform set_config('request.jwt.claim.sub', u.id::text, true);

      v_t0 := clock_timestamp();
      perform public.get_personal_feed('{}', 10);
      v_t1 := clock_timestamp();
      insert into eval_timings(kind, ms)
        values ('scale_feed', extract(epoch from (v_t1 - v_t0)) * 1000.0);

      v_t0 := clock_timestamp();
      perform public.get_for_you(20);
      v_t1 := clock_timestamp();
      insert into eval_timings(kind, ms)
        values ('scale_foryou', extract(epoch from (v_t1 - v_t0)) * 1000.0);
    end loop;
  end loop;
  execute 'reset role';
end $$;

-- Emit final single JSON object to stdout.
with feed_pages as (
  select user_id, round, count(distinct main_tag)::float8 as distinct_genres
  from eval_served
  where kind = 'feed'
  group by user_id, round
),
round_agg as (
  select round, round(avg(liked::int)::numeric, 4) as prec
  from eval_served
  where kind = 'feed'
  group by round
),
timing_agg as (
  select kind,
    round(percentile_cont(0.5) within group (order by ms)::numeric, 2) as p50,
    round(percentile_cont(0.95) within group (order by ms)::numeric, 2) as p95
  from eval_timings
  group by kind
)
select json_build_object(
  'feed_precision', (select round(avg(liked::int)::numeric, 4) from eval_served where kind = 'feed'),
  'feed_precision_by_round', (select json_object_agg(round::text, prec order by round) from round_agg),
  'feed_mean_p_like', (select round(avg(p_like)::numeric, 4) from eval_served where kind = 'feed'),
  'session2_precision', (select round(avg(liked::int)::numeric, 4) from eval_served where kind = 'session2'),
  'session2_hidden_count', (
    select count(*) from eval_served s join eval_hidden h using (user_id, drama_id) where s.kind = 'session2'
  ),
  'session2_recent_skip_count', (
    select count(*) from eval_served s join eval_skipped sk using (user_id, drama_id) where s.kind = 'session2'
  ),
  'foryou_precision', (select round(avg(liked::int)::numeric, 4) from eval_served where kind = 'foryou'),
  'foryou_hidden_count', (
    select count(*) from eval_served s join eval_hidden h using (user_id, drama_id) where s.kind = 'foryou'
  ),
  'seen_only_precision', (select round(avg(liked::int)::numeric, 4) from eval_served where kind = 'seen_only'),
  'seen_only_hidden_count', (
    select count(*) from eval_served s join eval_hidden h using (user_id, drama_id) where s.kind = 'seen_only'
  ),
  'seen_only_hidden_share', (
    select round(
      (select count(*)::numeric from eval_served s join eval_hidden h using (user_id, drama_id) where s.kind = 'seen_only')
      / nullif((select count(*)::numeric from eval_served where kind = 'seen_only'), 0),
      4
    )
  ),
  'ild', (select round(avg(distinct_genres)::numeric, 4) from feed_pages),
  'coverage', (select round((count(distinct drama_id)::numeric / 400.0), 4) from eval_served where kind = 'feed'),
  'longtail_share', (
    select round(avg((p.rk > 80)::int)::numeric, 4)
    from eval_served s join eval_pop_rank p on p.drama_id = s.drama_id
    where s.kind = 'feed'
  ),
  'fresh_share', (select round(avg((age_days <= 14)::int)::numeric, 4) from eval_served where kind = 'feed'),
  'feed_ms', (select json_build_object('p50', p50, 'p95', p95) from timing_agg where kind = 'feed'),
  'foryou_ms', (select json_build_object('p50', p50, 'p95', p95) from timing_agg where kind = 'foryou'),
  'scale_feed_ms', (select json_build_object('p50', p50, 'p95', p95) from timing_agg where kind = 'scale_feed'),
  'scale_foryou_ms', (select json_build_object('p50', p50, 'p95', p95) from timing_agg where kind = 'scale_foryou')
)::text;

rollback;
