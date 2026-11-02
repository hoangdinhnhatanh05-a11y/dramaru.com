-- Run after the two new migrations in BEGIN/ROLLBACK. No real accounts are changed.
create or replace function pg_temp.assert_true(ok boolean,label text) returns void language plpgsql as $$
begin if ok is distinct from true then raise exception 'FAIL: %',label; end if; end $$;
do $$
declare u uuid:=gen_random_uuid(); other_user uuid:=gen_random_uuid(); d uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); first_result json; second_result json; bulk_ids uuid[]; bulk_cost integer;
begin
 insert into auth.users(id,email,email_confirmed_at,is_anonymous)values(u,u||'@example.invalid',now(),false),(other_user,other_user||'@example.invalid',now(),false);
 insert into public.dramas(id,title,free_episodes,episode_price)values(d,'Playback coin fixture',1,10);
 insert into public.episodes(drama_id,episode_number,video_url)values(d,1,'https://example.invalid/free.mp4');
 insert into public.episodes(id,drama_id,episode_number,video_url)values(e,d,2,'https://example.invalid/locked.mp4');
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform public.save_progress_at(d,1,20,now()-interval '10 minutes');
 perform public.save_progress_at(d,1,40,now()-interval '1 minute');
 perform public.save_progress_at(d,1,25,now()-interval '5 minutes');
 perform pg_temp.assert_true((select position_seconds=40 from public.watch_history where user_id=u and drama_id=d),'late offline progress cannot overwrite newer progress');
 perform pg_temp.assert_true(public.get_drama_progress(d)::jsonb ? 'updated_at','resume response contains synchronization timestamp');
 perform public.save_progress_at(d,1,5,now());
 perform pg_temp.assert_true((select position_seconds=5 from public.watch_history where user_id=u and drama_id=d),'newer rewind is preserved');
 perform set_config('request.jwt.claim.sub',other_user::text,true);
 perform pg_temp.assert_true(public.get_drama_progress(d) is null,'progress belongs to its owner');
 perform public.save_progress_at(d,1,2,now());
 perform pg_temp.assert_true((select position_seconds=5 from public.watch_history where user_id=u and drama_id=d),'other account cannot change first viewer progress');
 perform set_config('request.jwt.claim.sub',u::text,true);
 update public.profiles set coins=30 where id=u;
 begin
  perform public.unlock_episodes_checked(d,array[e],9);
  raise exception 'price cap ignored';
 exception when raise_exception then if sqlerrm<>'PRICE_CHANGED' then raise; end if; end;
 perform pg_temp.assert_true((select coins=30 from public.profiles where id=u),'price change never charges');
 first_result:=public.unlock_episodes_checked(d,array[e],10);
 second_result:=public.unlock_episodes_checked(d,array[e],10);
 perform pg_temp.assert_true((first_result->>'spent')::int=10 and (second_result->>'spent')::int=0,'duplicate confirmation costs coins once');
 perform pg_temp.assert_true((select coins=20 from public.profiles where id=u),'authoritative balance matches debit');
 perform pg_temp.assert_true((select count(*)=1 from public.coin_transactions where user_id=u and reason='unlock'),'one debit ledger entry');
 perform pg_temp.assert_true(exists(select 1 from public.unlocks where user_id=u and episode_id=e),'episode access granted');
 perform set_config('request.jwt.claim.sub',other_user::text,true);
 update public.profiles set coins=0 where id=other_user;
 begin
  perform public.unlock_episodes_checked(d,array[e],10);
  raise exception 'insufficient balance ignored';
 exception when raise_exception then if sqlerrm<>'INSUFFICIENT_COINS' then raise; end if; end;
 perform pg_temp.assert_true(not exists(select 1 from public.unlocks where user_id=other_user and episode_id=e),'insufficient balance never grants access');
 perform set_config('request.jwt.claim.sub',u::text,true);
 insert into public.episodes(drama_id,episode_number,video_url)
 select d,n,'https://example.invalid/'||n::text||'.mp4' from generate_series(3,6) n;
 select array_agg(id) into bulk_ids from public.episodes where drama_id=d and episode_number>=3;
 bulk_cost:=(public.get_unlock_quote(d)->>'all_price')::integer;
 update public.profiles set coins=100 where id=u;
 first_result:=public.unlock_episodes_checked(d,bulk_ids,bulk_cost);
 perform pg_temp.assert_true((first_result->>'spent')::integer=bulk_cost,'bulk debit matches quote');
 perform pg_temp.assert_true((select coins=100-bulk_cost from public.profiles where id=u),'bulk balance is authoritative');
 perform pg_temp.assert_true((select count(*)=5 from public.unlocks where user_id=u),'all remaining episodes opened');
 perform pg_temp.assert_true(not has_function_privilege('anon','public.unlock_episodes_checked(uuid,uuid[],integer)','EXECUTE'),'guest API cannot spend');
 raise notice 'PASS: offline timestamps, account isolation, price cap, coin debit, duplicate request and insufficient balance';
end $$;
