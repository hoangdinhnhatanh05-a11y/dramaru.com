-- Tài khoản đã xóa nhưng trình duyệt/app khác vẫn giữ JWT cũ (còn hạn tới 1 giờ):
-- auth.uid() vẫn có giá trị nhưng không còn dòng trong auth.users, nên các hàm ghi
-- dữ liệu bị lỗi khóa ngoại (HTTP 409). Trả về NOT_AUTHENTICATED rõ ràng thay vì vậy.

create or replace function public._require_user() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null or not exists (select 1 from auth.users where id = v_uid) then
    raise exception 'NOT_AUTHENTICATED';
  end if;
  return v_uid;
end;
$$;
revoke execute on function public._require_user() from public, anon, authenticated;

create or replace function public.record_consent(
  p_type text, p_version text, p_source text, p_granted boolean default true)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_headers json := nullif(current_setting('request.headers', true), '')::json;
  v_row public.consents;
begin
  if p_type is null or p_type not in ('pd_processing', 'terms', 'marketing', 'cookies') then
    raise exception 'BAD_CONSENT_TYPE';
  end if;
  if p_source is null or p_source not in ('web', 'ios', 'android') then
    raise exception 'BAD_SOURCE';
  end if;
  if p_version is null or p_version !~ '^[A-Za-z0-9._-]{1,64}$' then
    raise exception 'BAD_VERSION';
  end if;

  -- chống ghi rác: tối đa 20 dòng mỗi giờ cho mỗi người dùng
  perform pg_advisory_xact_lock(hashtextextended('consents:' || v_uid::text, 0));
  if (select count(*) from public.consents
       where user_id = v_uid and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'TOO_MANY_REQUESTS';
  end if;

  insert into public.consents (user_id, consent_type, document_version, granted, source, ip, user_agent)
  values (v_uid, p_type, p_version, coalesce(p_granted, true), p_source,
          public._request_ip(), left(v_headers ->> 'user-agent', 500))
  returning * into v_row;

  return json_build_object('id', v_row.id, 'created_at', v_row.created_at);
end;
$$;

create or replace function public.add_comment(p_episode_id uuid, p_content text) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_name text;
begin
  select display_name into v_name from public.profiles where id = v_uid;
  insert into public.comments (episode_id, user_id, display_name, content)
  values (p_episode_id, v_uid, coalesce(v_name, 'Зритель'), btrim(p_content));
  update public.episodes set comment_count = comment_count + 1 where id = p_episode_id;
  return json_build_object('ok', true);
end;
$$;

-- lưu tiến độ là việc nền: với tài khoản đã xóa thì bỏ qua, không báo lỗi
create or replace function public.save_progress(p_drama_id uuid, p_episode_number int, p_position_seconds int)
returns void
language sql security definer set search_path = '' as $$
  insert into public.watch_history (user_id, drama_id, episode_number, position_seconds, updated_at)
  select auth.uid(), p_drama_id, p_episode_number, greatest(p_position_seconds, 0), now()
  where exists (select 1 from auth.users where id = auth.uid())
  on conflict (user_id, drama_id) do update
    set episode_number = excluded.episode_number,
        position_seconds = excluded.position_seconds,
        updated_at = now()
$$;

create or replace function public.toggle_favorite(p_drama_id uuid) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
begin
  delete from public.favorites where user_id = v_uid and drama_id = p_drama_id;
  if found then
    return json_build_object('is_favorite', false);
  end if;
  insert into public.favorites (user_id, drama_id) values (v_uid, p_drama_id);
  return json_build_object('is_favorite', true);
end;
$$;

create or replace function public.claim_daily_checkin() returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_today date := public._today();
  v_last public.daily_checkins;
  v_rewards jsonb := coalesce(public._setting('checkin_rewards'), '[10]'::jsonb);
  v_streak int := 1;
  v_reward int;
  v_coins int;
begin
  select * into v_last from public.daily_checkins
   where user_id = v_uid order by day desc limit 1;
  if found and v_last.day = v_today then raise exception 'ALREADY_CLAIMED'; end if;
  if found and v_last.day = v_today - 1 then v_streak := v_last.streak + 1; end if;
  v_reward := (v_rewards ->> ((v_streak - 1) % jsonb_array_length(v_rewards)))::int;

  -- khóa chính (user_id, day) chặn việc nhận hai lần trong một ngày
  insert into public.daily_checkins (user_id, day, streak, coins) values (v_uid, v_today, v_streak, v_reward);
  update public.profiles set coins = coins + v_reward where id = v_uid returning coins into v_coins;
  insert into public.coin_transactions (user_id, amount, reason) values (v_uid, v_reward, 'checkin');
  return json_build_object('reward', v_reward, 'streak', v_streak, 'coins', v_coins);
end;
$$;
