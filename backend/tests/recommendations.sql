\set ON_ERROR_STOP on
begin;
-- Dữ liệu local cô lập trong transaction; rollback cả thay đổi fixture cũ.
update public.dramas set is_published=false;
create temporary table reco_ids(name text primary key, id uuid default gen_random_uuid());
insert into reco_ids(name) values ('user'),('other'),('romance'),('action'),('watched'),('ongoing'),('season1'),('season2'),('season3'),('adult'),('draft'),('skip'),('no-duration');
-- registered accounts (verified email): history and signals are account data only
insert into auth.users(id,email,email_confirmed_at,is_anonymous)
  select id, id||'@example.invalid', now(), false from reco_ids where name in ('user','other');
insert into public.dramas(id,title,tags,is_published,age_rating,sort_order,season_group,season_number,created_at)
select id,'[TEST reco] '||name,
 case when name in ('romance','watched','ongoing') then array['Романтика'] else array['Боевик'] end,
 name<>'draft',case when name='adult' then 18 else 16 end,
 case when name='action' then 0 else 100 end,
 case when name like 'season%' then 'reco-season' end,
 case when name like 'season%' then right(name,1)::int end,
 now()-interval '10 days'
from reco_ids where name not in ('user','other');
insert into public.episodes(drama_id,episode_number,video_url,duration_seconds)
select id, n, 'https://example.test/reco.mp4', case when name='no-duration' then null else 100 end
from reco_ids cross join generate_series(1,4) n where name not in ('user','other');
grant select on reco_ids to authenticated, anon;
select set_config('request.jwt.claim.sub',(select id::text from reco_ids where name='user'),true);
set local role authenticated;
do $$
declare d uuid := (select id from reco_ids where name='romance'); r jsonb;
begin
  perform public.record_feed_view(d,6);
  assert (select max_position_seconds from public.episode_views where drama_id=d)=6, 'feed records episode progress';
  assert not exists(select 1 from public.watch_history where drama_id=d), 'feed preview does not create history';
  assert public.get_continue_watching()::jsonb='[]'::jsonb, 'preview is not continue watching';
  assert exists(select 1 from jsonb_array_elements(public.get_for_you(50)::jsonb) x where x->>'drama_id'=d::text), 'preview remains eligible for you';
  perform public.save_progress(d,1,6);
  assert exists(select 1 from jsonb_array_elements(public.get_continue_watching()::jsonb) x where x->'drama_meta'->>'drama_id'=d::text), 'player progress is continue watching';
  assert not exists(select 1 from jsonb_array_elements(public.get_for_you(50)::jsonb) x where x->>'drama_id'=d::text), 'started series excluded from for you';
  perform public.record_feed_view(d,1000000);
  perform public.record_feed_view(d,1);
  assert (select max_position_seconds=100 and completed from public.episode_views where drama_id=d), 'feed shares bounded maximum and completion rules';
  assert (select position_seconds from public.watch_history where drama_id=d)=6, 'feed never overwrites existing continue position';
  perform public.record_feed_view((select id from reco_ids where name='draft'),50);
  perform public.record_feed_view(gen_random_uuid(),50);
  assert not exists(select 1 from public.episode_views where drama_id=(select id from reco_ids where name='draft')), 'draft feed progress ignored';
end $$;
-- App progress goes through the offline queue (save_progress_at): it must feed episode_views too.
do $$
declare d uuid := (select id from reco_ids where name='action'); r json;
begin
  r := public.save_progress_at(d,2,100,now());
  assert (r->>'saved')::boolean, 'offline progress saved';
  -- viewers cannot read episodes directly (video URLs), so check this drama's single view row
  assert (select count(*)=1 and bool_and(completed) and max(max_position_seconds)=100
          from public.episode_views where drama_id=d), 'offline progress marks the episode completed';
  r := public.save_progress_at(d,1,3,now()-interval '1 hour');
  assert not (r->>'saved')::boolean, 'late offline write keeps newer continue position';
  assert (select episode_number from public.watch_history where drama_id=d)=2, 'continue keeps episode 2';
  assert (select count(*) filter (where completed)=1 and max(max_position_seconds)=100
          from public.episode_views where drama_id=d), 'late write never lowers episode progress';
  r := public.save_progress_at((select id from reco_ids where name='draft'),1,50,now());
  assert not (r->>'saved')::boolean, 'draft offline progress ignored';
end $$;
reset role;
delete from public.watch_history where user_id=(select id from reco_ids where name='user');
delete from public.episode_views where user_id=(select id from reco_ids where name='user');
set local role authenticated;
do $$
declare r jsonb; base jsonb; other_result jsonb; d uuid; e uuid; n bigint;
begin
  base:=public.get_for_you(50)::jsonb;
  assert base->0->>'drama_id'=(select id::text from reco_ids where name='action'),'cold start editorial ordering';
  perform set_config('request.jwt.claim.sub',(select id::text from reco_ids where name='other'),true);
  other_result:=public.get_for_you(50)::jsonb;
  assert base=other_result,'cold users share ordering';
  perform set_config('request.jwt.claim.sub',(select id::text from reco_ids where name='user'),true);
  perform public.set_genre_prefs(array[' РОМАНТИКА ','bogus']);
  assert public.get_genre_prefs()::jsonb->'tags'='["романтика"]'::jsonb,'normalized existing tags only';
  r:=public.get_for_you(1)::jsonb;
  assert r->0->'tags' ? 'Романтика','romance affinity ranks first';
  perform public.save_progress((select id from reco_ids where name='watched'),4,99999);
  perform public.save_progress((select id from reco_ids where name='ongoing'),1,30);
  r:=public.get_for_you(50)::jsonb;
  assert not exists(select 1 from jsonb_array_elements(r) x where x->>'drama_id' in(select id::text from reco_ids where name in('watched','ongoing'))),'finished and ongoing excluded';
  assert (select completed and max_position_seconds=100 from public.episode_views where drama_id=(select id from reco_ids where name='watched')),'clamp and completion';
  perform public.save_progress((select id from reco_ids where name='no-duration'),1,999999);
  assert (select not completed and max_position_seconds=86400 from public.episode_views where drama_id=(select id from reco_ids where name='no-duration')),'unknown duration remains incomplete';
  perform public.save_progress((select id from reco_ids where name='draft'),1,30);
  assert not exists(select 1 from public.watch_history where drama_id=(select id from reco_ids where name='draft')),'draft ignored';
  perform public.save_progress((select id from reco_ids where name='season1'),4,95);
  r:=public.get_for_you(50)::jsonb;
  assert r->0->>'drama_id'=(select id::text from reco_ids where name='season2'),'next season bonus';
  assert (select count(*) from jsonb_array_elements(r) x where x->>'season_group'='reco-season')=1,'one season per franchise';
  perform set_config('request.jwt.claim.sub',(select id::text from reco_ids where name='other'),true);
  perform public.save_progress((select id from reco_ids where name='season1'),4,95);
  assert public.get_for_you(1)::jsonb->0->>'drama_id'=(select id::text from reco_ids where name='season2'), 'next season even with only one interacted drama and no genres';
  perform set_config('request.jwt.claim.sub',(select id::text from reco_ids where name='user'),true);
  r:=public.get_related_dramas_for_me((select id from reco_ids where name='action'),12)::jsonb;
  assert not exists(select 1 from jsonb_array_elements(r) x where x->>'drama_id'=(select id::text from reco_ids where name='watched')), 'related excludes completed';
  d:=(select id from reco_ids where name='skip');
  perform public.record_feed_signals(jsonb_build_array(jsonb_build_object('drama_id',d,'kind','skip'),jsonb_build_object('drama_id',d,'kind','skip'),jsonb_build_object('drama_id','broken','kind','shown'),jsonb_build_object('drama_id',d,'kind','bad')));
  r:=public.get_personal_feed('{}',50)::jsonb;
  assert not exists(select 1 from jsonb_array_elements(r) x where x->'drama_meta'->>'drama_id'=d::text),'two skips hidden while normal candidates remain';
  assert not exists(select 1 from jsonb_array_elements(r) x where (x->'drama_meta'->>'age_rating')::int>=18),'no adult feed';
  perform public.record_consent('recommendations','test','ios',false);
  assert not exists(select 1 from public.feed_signals) and not exists(select 1 from public.user_genre_prefs),'withdrawal clears personalization';
  assert exists(select 1 from public.episode_views) and exists(select 1 from public.watch_history),'functional history retained';
  assert public.get_for_you(50)::jsonb=base,'disabled means general order';
  perform public.record_feed_signals(jsonb_build_array(jsonb_build_object('drama_id',d,'kind','shown')));
  perform public.set_genre_prefs(array['Боевик']);
  assert not exists(select 1 from public.feed_signals) and not exists(select 1 from public.user_genre_prefs),'disabled writes ignored';
  -- Đọc bảng người khác bị RLS che.
  perform set_config('request.jwt.claim.sub',(select id::text from reco_ids where name='other'),true);
  assert not exists(select 1 from public.episode_views where user_id<>(select id from reco_ids where name='other')),'RLS own rows only';
  begin insert into public.feed_signals(user_id,drama_id) values(auth.uid(),d); raise exception 'direct write allowed';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',(select id::text from reco_ids where name='user'),true);
  perform public.record_consent('recommendations','test','ios',true);
  begin perform public.set_genre_prefs(array_fill('Боевик'::text,array[6])); raise exception 'accepted 6 tags';
  exception when raise_exception then assert sqlerrm='TOO_MANY_TAGS'; end;
  begin perform public.set_genre_prefs(array[repeat('x',41)]); raise exception 'accepted long tag';
  exception when raise_exception then assert sqlerrm='TAG_TOO_LONG'; end;
  begin perform public.get_personal_feed(array_fill(d,array[501])); raise exception 'accepted 501 exclusions';
  exception when raise_exception then assert sqlerrm='TOO_MANY_EXCLUSIONS'; end;
  perform public.record_feed_signals((select jsonb_agg(jsonb_build_object('drama_id',d,'kind','shown')) from generate_series(1,70)));
  assert (select shown_count from public.feed_signals where drama_id=d)=50,'event batches clipped';
  assert jsonb_array_length(public.get_personal_feed('{}',0)::jsonb)=1,'page limit lower bound';
end $$;
reset role;
-- record_play: tổng, ngày UTC, hai tài khoản, ngày mới, chưa publish.
do $$
declare e uuid := (select id from public.episodes where drama_id=(select id from reco_ids where name='romance') and episode_number=1);
begin
  perform public.record_play(e); perform public.record_play(e);
  assert (select play_count from public.episodes where id=e)=1,'one counted play per user/episode/day';
  assert (select plays from public.drama_daily_plays where drama_id=(select id from reco_ids where name='romance'))=1;
  update public.episode_views set last_play_counted_on=last_play_counted_on-1 where episode_id=e;
  perform public.record_play(e);
  assert (select play_count from public.episodes where id=e)=2,'new day counted';
  perform public.record_play((select id from public.episodes where drama_id=(select id from reco_ids where name='draft') and episode_number=1));
  assert not exists(select 1 from public.drama_daily_plays where drama_id=(select id from reco_ids where name='draft'));
end $$;
-- Kiểm tra cửa sổ skip: một skip cũ + một mới không được chặn.
update public.feed_signals set skip_count=2, previous_skip_at=now()-interval '15 days',last_skip_at=now()
where drama_id=(select id from reco_ids where name='skip');
do $$ begin
  assert exists(select 1 from public._reco_candidates(false,false,'{}') where id=(select id from reco_ids where name='skip')), 'old skip does not block';
end $$;
-- Phân trang chung: không lặp đến hết danh mục; sau đó quay vòng thay vì rỗng.
select public.record_consent('recommendations','test','ios',false);
do $$
declare seen uuid[]:='{}'; r jsonb; ids uuid[]; i int;
begin
  for i in 1..4 loop
    r:=public.get_personal_feed(seen,2)::jsonb;
    assert jsonb_array_length(r)>0,'not empty while eligible titles exist';
    select array_agg((x->'drama_meta'->>'drama_id')::uuid) into ids from jsonb_array_elements(r) x;
    assert not seen && ids,'exclusions avoid duplicates before catalog exhaustion';
    seen:=seen||ids;
  end loop;
  r:=public.get_personal_feed(array(select id from public.dramas),50)::jsonb;
  assert jsonb_array_length(r)>0,'exhausted exclusions relax';
end $$;
set local role anon;
do $$ begin
  begin perform public.get_personal_feed(); raise exception 'anon allowed'; exception when insufficient_privilege then null; end;
  begin perform public.record_feed_view(gen_random_uuid(),6); raise exception 'anon feed view allowed'; exception when insufficient_privilege then null; end;
  begin perform public.record_feed_signals('[]'); raise exception 'anon write allowed'; exception when insufficient_privilege then null; end;
  begin perform public.get_for_you(); raise exception 'anon shelf allowed'; exception when insufficient_privilege then null; end;
  begin perform public.get_genre_prefs(); raise exception 'anon prefs allowed'; exception when insufficient_privilege then null; end;
  begin perform public._reco_enabled(gen_random_uuid()); raise exception 'internal exposed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
-- Rút pd_processing dừng gợi ý ngay, không phụ thuộc xóa tài khoản phía client.
do $$
declare d uuid := (select id from reco_ids where name='romance');
begin
  perform public.record_consent('recommendations','test','ios',true);
  perform public.set_genre_prefs(array['Романтика']);
  perform public.record_feed_signals(jsonb_build_array(jsonb_build_object('drama_id',d,'kind','open')));
  assert public._reco_enabled(auth.uid()), 'enabled before full withdrawal';
  assert exists(select 1 from public.feed_signals where user_id=auth.uid());
  assert exists(select 1 from public.user_genre_prefs where user_id=auth.uid());
  perform public.record_consent('pd_processing','test','ios',false);
  assert not public._reco_enabled(auth.uid()), 'pd withdrawal disables personalization';
  assert not exists(select 1 from public.feed_signals where user_id=auth.uid()), 'pd withdrawal clears signals';
  assert not exists(select 1 from public.user_genre_prefs where user_id=auth.uid()), 'pd withdrawal clears genres';
  perform public.record_feed_signals(jsonb_build_array(jsonb_build_object('drama_id',d,'kind','shown')));
  perform public.set_genre_prefs(array['Романтика']);
  assert not exists(select 1 from public.feed_signals where user_id=auth.uid()), 'signals ignored after pd withdrawal';
  assert not exists(select 1 from public.user_genre_prefs where user_id=auth.uid()), 'genre writes ignored after pd withdrawal';
  perform public.record_consent('pd_processing','test','ios',true);
  assert public._reco_enabled(auth.uid()), 'pd consent restores enabled recommendations';
  perform public.record_consent('recommendations','test','ios',false);
  perform public.record_consent('pd_processing','test','ios',false);
  perform public.record_consent('pd_processing','test','ios',true);
  assert not public._reco_enabled(auth.uid()), 'pd renewal does not override recommendation withdrawal';
  perform public.record_consent('pd_processing','test','ios',false);
  perform public.record_consent('recommendations','test','ios',true);
  assert not public._reco_enabled(auth.uid()), 'recommendation renewal does not override pd withdrawal';
  perform public.record_consent('pd_processing','test','ios',true);
  assert public._reco_enabled(auth.uid()), 'both latest consents permit personalization';
end $$;
-- Chuẩn hóa khoảng trắng Unicode/ASCII trước khi dedup; kiểm tra đường ghi admin.
insert into public.admin_users(user_id) select id from reco_ids where name='user';
-- admin functions need a session that passed the authenticator-app code (aal2)
select set_config('request.jwt.claims',json_build_object('sub',(select id from reco_ids where name='user'),'aal','aal2')::text,true);
do $$ declare d uuid; begin
  d:=public.admin_upsert_drama(p_title=>'[TEST tags]',p_is_published=>false,
    p_tags=>array[E'\t Романтика  ','романтика',' Любовь    и месть ','']);
  assert (select tags from public.dramas where id=d)=array['Романтика','Любовь и месть'], 'admin normalizes and deduplicates tags';
  delete from public.dramas where id=d;
end $$;
-- Điểm open: dùng user/genre riêng, bỏ random và có tag favorite +3 làm mốc chuẩn hóa.
-- Nếu nhân open_count, test 50 lần mở và giảm nửa sau 30 ngày sẽ thất bại.
do $$
declare
  v_uid uuid := gen_random_uuid(); v_owner text := auth.uid()::text;
  v_open uuid := gen_random_uuid(); v_closed uuid := gen_random_uuid(); v_anchor uuid := gen_random_uuid();
  v_weights jsonb := public._setting('reco_weights');
  v_open_score float8; v_closed_score float8; v_score float8; v_ids text[];
begin
  insert into auth.users(id,email,email_confirmed_at,is_anonymous)
    values(v_uid, v_uid||'@example.invalid', now(), false);
  insert into public.dramas(id,title,tags,created_at) values
    (v_open,'[TEST open]',array['reco-open-only'],now()-interval '10 days'),
    (v_closed,'[TEST unopened]',array['reco-unopened-only'],now()-interval '10 days'),
    (v_anchor,'[TEST anchor]',array['reco-anchor-only'],now()-interval '10 days');
  insert into public.episodes(drama_id,episode_number,video_url,duration_seconds)
    select d,n,'https://example.test/reco-open.mp4',100
    from unnest(array[v_open,v_closed,v_anchor]) d cross join generate_series(1,2) n;
  perform set_config('request.jwt.claim.sub',v_uid::text,true);
  update public.app_settings set value=value || '{"random":0,"open":1}'::jsonb where key='reco_weights';
  perform public.record_feed_view(v_closed,6);
  perform public.toggle_favorite(v_anchor);
  perform public.record_feed_signals(jsonb_build_array(jsonb_build_object('drama_id',v_open,'kind','open')));
  select score into v_open_score from public._reco_candidates(false,false,'{}') where id=v_open;
  select score into v_closed_score from public._reco_candidates(false,false,'{}') where id=v_closed;
  assert v_open_score>v_closed_score, 'opened series scores above equivalent unopened series';
  select array_agg(x->>'drama_id' order by ord) into v_ids
    from jsonb_array_elements(public.get_for_you(50)::jsonb) with ordinality r(x,ord);
  assert array_position(v_ids,v_open::text)<array_position(v_ids,v_closed::text), 'opened series ranks ahead in shelf';
  perform public.record_feed_signals((select jsonb_agg(jsonb_build_object('drama_id',v_open,'kind','open')) from generate_series(1,49)));
  select score into v_score from public._reco_candidates(false,false,'{}') where id=v_open;
  assert abs(v_score-v_open_score)<0.000000001, 'open contributes once regardless of count';
  update public.feed_signals set last_open_at=now()-interval '30 days' where user_id=v_uid and drama_id=v_open;
  select score into v_score from public._reco_candidates(false,false,'{}') where id=v_open;
  assert abs((v_score-v_closed_score)-(v_open_score-v_closed_score)/2)<0.000000001, 'open points decay by half in 30 days';
  update public.app_settings set value=v_weights where key='reco_weights';
  perform set_config('request.jwt.claim.sub',v_owner,true);
  delete from auth.users where id=v_uid;
  delete from public.dramas where id in(v_open,v_closed,v_anchor);
end $$;
-- Fixture hiệu năng: 1.000 phim, 10.000 dòng tương tác trên cùng user (trường hợp nặng).
insert into public.dramas(id,title,tags,is_published,created_at)
select md5('reco-bench-'||n)::uuid,'[TEST bench] '||n,array[case when n%2=0 then 'Романтика' else 'Боевик' end],true,now()-n*interval '1 hour'
from generate_series(1,1000) n;
insert into public.episodes(id,drama_id,episode_number,video_url,duration_seconds)
select md5('reco-episode-'||n||'-'||e)::uuid,md5('reco-bench-'||n)::uuid,e,'https://example.test/bench.mp4',100
from generate_series(1,1000) n cross join generate_series(1,10) e;
insert into public.episode_views(user_id,episode_id,drama_id,max_position_seconds)
select (select id from reco_ids where name='user'),id,drama_id,30 from public.episodes where video_url='https://example.test/bench.mp4';
-- 300/ngày, kể cả request cho tập khác sau khi chạm giới hạn.
update public.episode_views set last_play_counted_on=(now() at time zone 'UTC')::date
where user_id=(select id from reco_ids where name='user') and episode_id in(select id from public.episodes where video_url='https://example.test/bench.mp4' limit 300);
do $$ begin
  perform public.record_play((select id from public.episodes where drama_id=(select id from reco_ids where name='action') and episode_number=1));
  assert (select play_count from public.dramas where id=(select id from reco_ids where name='action'))=0,'daily 300 cap';
end $$;
select public.record_consent('recommendations','test','ios',true);
select public.set_genre_prefs(array['Романтика']);
analyze public.dramas; analyze public.episodes; analyze public.episode_views;
explain (analyze, buffers) select public.get_personal_feed('{}',10);
explain (analyze, buffers) select public.get_for_you(20);
do $$ begin
  assert jsonb_array_length(public.get_personal_feed('{}',1000)::jsonb)<=50, 'upper page limit';
end $$;
rollback;
\echo PASS: feed-only and offline progress, public/private related, full consent withdrawal, open scoring/decay, ranking, exclusions, seasons, counting, limits, RLS and benchmark; fixtures rolled back.
