-- Run with the migration in a BEGIN/ROLLBACK transaction; fixture data only.
create or replace function pg_temp.assert_true(ok boolean,label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %',label; end if;
end $$;
create or replace function pg_temp.expect_account_required(statement text) returns void
language plpgsql as $$ begin
  begin
    execute statement;
    raise exception 'Guest operation unexpectedly succeeded: %',statement;
  exception when raise_exception then
    if sqlerrm<>'ACCOUNT_REQUIRED' then raise; end if;
  end;
end $$;
do $$
declare guest uuid:=gen_random_uuid(); member uuid:=gen_random_uuid();
  drama uuid:=gen_random_uuid(); episode uuid:=gen_random_uuid();
  wallet json; bonus integer:=public.signup_bonus_coins();
begin
  insert into auth.users(id,is_anonymous) values(guest,true);
  insert into auth.users(id,email,is_anonymous)
    values(member,member||'@example.invalid',false);
  perform pg_temp.assert_true((select coins=0 from public.profiles where id=guest),'guest receives no signup coins');
  perform pg_temp.assert_true((select coins=0 from public.profiles where id=member),'unverified email receives no coins');
  update auth.users set email_confirmed_at=now() where id=member;
  update auth.users set email_confirmed_at=now() where id=member;
  perform pg_temp.assert_true((select coins=bonus from public.profiles where id=member),'verified signup receives bonus once');
  perform pg_temp.assert_true((select count(*)=1 from public.coin_transactions where user_id=member and reason='signup_bonus'),'single signup ledger entry');
  insert into public.dramas(id,title,free_episodes,tags) values(drama,'Guest policy fixture',1,array['fixture']);
  insert into public.episodes(id,drama_id,episode_number,video_url) values(episode,drama,1,'https://example.invalid/free.mp4');
  perform set_config('request.jwt.claim.sub',guest::text,true);
  wallet:=public.get_my_wallet();
  perform pg_temp.assert_true((wallet->>'coins')::int=0 and not (wallet->>'is_vip')::bool,'guest wallet has no privileges');
  perform pg_temp.assert_true(public.get_drama_list(drama) is not null,'guest can browse episodes');
  perform pg_temp.expect_account_required('select public.claim_daily_checkin()');
  perform pg_temp.expect_account_required(format('select public.toggle_favorite(%L)',drama));
  perform pg_temp.expect_account_required(format('select public.save_progress_at(%L,1,12,now())',drama));
  perform pg_temp.expect_account_required(format('select public.save_progress(%L,1,12)',drama));
  perform pg_temp.expect_account_required(format('select public.record_feed_view(%L,12)',drama));
  -- lượt xem của khách vào bộ đếm chung, không thành lịch sử xem
  perform public.record_play(episode);
  perform pg_temp.assert_true(not exists(select 1 from public.episode_views where user_id=guest),'guest play keeps no history');
  perform pg_temp.assert_true(exists(select 1 from public.guest_plays where user_id=guest and episode_id=episode),'guest play counted');
  perform pg_temp.expect_account_required('select public.set_genre_prefs(array[''fixture''])');
  perform pg_temp.expect_account_required(format('update public.profiles set coins=10 where id=%L',guest));
  perform pg_temp.expect_account_required(format('update public.profiles set vip_until=now()+interval ''1 day'' where id=%L',guest));
  perform pg_temp.expect_account_required(format('update public.profiles set display_name=''Saved'' where id=%L',guest));
  perform pg_temp.expect_account_required('select public.create_payment_order(''vip_month'')');
  perform pg_temp.expect_account_required(format('select public.grant_purchase(%L,''dev'',''vip_month'',''fixture-guest-purchase'')',guest));
  perform pg_temp.assert_true(not exists(select 1 from public.watch_history where user_id=guest),'guest progress remains empty');
  perform pg_temp.assert_true(not exists(select 1 from public.coin_transactions where user_id=guest),'guest ledger remains empty');
  perform set_config('request.jwt.claim.sub',member::text,true);
  perform public.claim_daily_checkin();
  perform public.toggle_favorite(drama);
  perform public.save_progress_at(drama,1,12,now());
  perform pg_temp.assert_true(exists(select 1 from public.favorites where user_id=member),'registered favorites work');
  perform pg_temp.assert_true(exists(select 1 from public.watch_history where user_id=member),'registered progress works');
  perform pg_temp.assert_true((select coins>bonus from public.profiles where id=member),'registered rewards work');
  begin
    perform public.delete_my_account();
    raise exception 'Account deletion unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm<>'ACCOUNT_DELETION_DISABLED' then raise; end if;
  end;
  perform pg_temp.assert_true(exists(select 1 from auth.users where id=member),'deletion endpoint preserves account');
  perform pg_temp.assert_true(not has_function_privilege('authenticated','public.delete_my_account()','EXECUTE'),'old clients cannot invoke deletion');
  raise notice 'PASS: verified signup, guest limits, member features and disabled deletion';
end $$;
