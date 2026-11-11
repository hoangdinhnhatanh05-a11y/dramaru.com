-- 18+ dramas stay out of every list unless the client asks with
-- p_include_adult = true. The iOS app (App Store 16+) never asks, so this is
-- what an iPhone sees. The feeds never return 18+ at all.
-- Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/adult-hidden-by-default.sql
create or replace function pg_temp.assert_true(ok boolean,label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %',label; end if;
end $$;
create or replace function pg_temp.has_drama(j json,id uuid) returns boolean
language sql as $$
  select coalesce(j::text like '%'||id::text||'%', false)
$$;
do $$
declare teen uuid:=gen_random_uuid(); adult uuid:=gen_random_uuid();
  viewer uuid:=gen_random_uuid(); tag text:='adultfixture'||floor(random()*1e6)::text;
  feed json;
begin
  insert into public.dramas(id,title,free_episodes,tags,age_rating,is_published) values
    (teen,'Teen fixture '||tag,1,array[tag],16,true),
    (adult,'Adult fixture '||tag,1,array[tag,tag||'x'],18,true);
  insert into public.episodes(drama_id,episode_number,video_url) values
    (teen,1,'https://example.invalid/teen.mp4'),(adult,1,'https://example.invalid/adult.mp4');
  insert into auth.users(id,email,is_anonymous,email_confirmed_at)
    values(viewer,viewer||'@example.invalid',false,now());
  perform set_config('request.jwt.claim.sub',viewer::text,true);

  perform pg_temp.assert_true(pg_temp.has_drama(public.search_dramas(tag),teen),'search lists 16+');
  perform pg_temp.assert_true(not pg_temp.has_drama(public.search_dramas(tag),adult),'search hides 18+ by default');
  perform pg_temp.assert_true(not pg_temp.has_drama(public.search_dramas(tag,false),adult),'search hides 18+ when not asked');
  perform pg_temp.assert_true(pg_temp.has_drama(public.search_dramas(tag,true),adult),'search lists 18+ only when asked');

  perform pg_temp.assert_true(not pg_temp.has_drama(public.get_drama_catalog('new',tag,0,60,false),adult),'catalog hides 18+');
  perform pg_temp.assert_true(pg_temp.has_drama(public.get_drama_catalog('new',tag,0,60,false),teen),'catalog lists 16+');
  perform pg_temp.assert_true(not (public.get_drama_genres(200,false)::text like '%'||tag||'x%'),'genres of 18+ only dramas are hidden');
  perform pg_temp.assert_true(pg_temp.has_drama(public.get_related_dramas(teen,20,true),adult),'related lists 18+ only when asked');
  perform pg_temp.assert_true(not pg_temp.has_drama(public.get_related_dramas(teen,20,false),adult),'related hides 18+');
  perform pg_temp.assert_true(not pg_temp.has_drama(public.get_related_dramas_for_me(teen,20,false),adult),'personal related hides 18+');
  perform pg_temp.assert_true(not pg_temp.has_drama(public.get_for_you(50,false),adult),'for-you hides 18+');

  select json_agg(x) into feed from (select public.get_drama_feed(o,50) x from generate_series(0,500,50) o) s;
  perform pg_temp.assert_true(not pg_temp.has_drama(feed,adult),'public feed never has 18+');
  perform pg_temp.assert_true(not pg_temp.has_drama(public.get_personal_feed('{}',50),adult),'personal feed never has 18+');
  raise notice 'PASS: 18+ dramas hidden from lists unless requested, never in feeds';
end $$;
