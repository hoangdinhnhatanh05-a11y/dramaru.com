-- Preserve existing fields; expose the server's reward boundary so local
-- reminders never assume that a phone's midnight is the reward reset.
create or replace function public.get_checkin_status() returns json
language plpgsql stable security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_today date := public._today();
  v_zone text := coalesce(public._setting('timezone') #>> '{}', 'Europe/Moscow');
  v_last public.daily_checkins;
  v_rewards jsonb := coalesce(public._setting('checkin_rewards'), '[10]'::jsonb);
  v_streak int := 0;
  v_claimed boolean := false;
begin
  select * into v_last from public.daily_checkins
   where user_id = v_uid order by day desc limit 1;
  if found then
    v_claimed := v_last.day = v_today;
    if v_last.day >= v_today - 1 then v_streak := v_last.streak; end if;
  end if;
  return json_build_object(
    'claimed_today', v_claimed, 'streak', v_streak, 'rewards', v_rewards,
    'next_index', v_streak % jsonb_array_length(v_rewards),
    'next_reward', (v_rewards ->> (v_streak % jsonb_array_length(v_rewards)))::int,
    'next_claim_at', case when v_claimed then
      (v_today + 1)::timestamp at time zone v_zone else now() end);
end;
$$;
revoke execute on function public.get_checkin_status() from public, anon;
grant execute on function public.get_checkin_status() to authenticated;

-- A notification carries an identifier only. Resolve current, published
-- metadata when it is opened; playback still checks age/access as usual.
create or replace function public.get_reminder_drama(p_drama_id uuid) returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  perform public._require_user();
  return (select public._drama_meta(d) from public.dramas d
          where d.id = p_drama_id and d.is_published);
end;
$$;
revoke execute on function public.get_reminder_drama(uuid) from public, anon;
grant execute on function public.get_reminder_drama(uuid) to authenticated;
