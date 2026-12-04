-- PostgreSQL's regex engine limits {m,n} repetition counts to 255 (RE_DUP_MAX).
-- Check token length via char_length() and validate allowed character classes cleanly.
create or replace function public.save_mobile_push_token(
  p_platform              text,
  p_token                 text,
  p_apns_environment      text default 'production',
  p_rewards               boolean default true,
  p_continue              boolean default true,
  p_recommendations       boolean default true,
  p_include_adult         boolean default false,
  p_reward_time           text default '20:00',
  p_timezone              text default 'Europe/Moscow'
) returns json
language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := public._require_user();
  clean_token text := btrim(coalesce(p_token, ''));
  env text := case when p_platform = 'ios' then coalesce(p_apns_environment, 'production') else 'production' end;
  zone text := coalesce(nullif(btrim(p_timezone), ''), 'Europe/Moscow');
  allow_adult boolean := (p_platform = 'android') and coalesce(p_include_adult, false);
  existing public.mobile_push_tokens;
  saved public.mobile_push_tokens;
begin
  if p_platform is null or p_platform not in ('ios', 'android') then
    raise exception 'BAD_PLATFORM' using errcode = '22023';
  end if;
  if p_platform = 'ios' then
    if char_length(clean_token) not between 64 and 512 or clean_token ~ '[^0-9a-fA-F]' then
      raise exception 'BAD_PUSH_TOKEN' using errcode = '22023';
    end if;
    clean_token := lower(clean_token);
  else
    if char_length(clean_token) not between 20 and 4096 or clean_token ~ '[^A-Za-z0-9:_-]' then
      raise exception 'BAD_PUSH_TOKEN' using errcode = '22023';
    end if;
  end if;
  if env not in ('production', 'sandbox') then
    raise exception 'BAD_APNS_ENVIRONMENT' using errcode = '22023';
  end if;
  if p_reward_time is null or p_reward_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
     or not exists (select 1 from pg_timezone_names where name = zone) then
    raise exception 'BAD_REMINDER_TIME' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('mobile-push-user:' || uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('mobile-push:' || p_platform || ':' || clean_token, 0));

  select * into existing
    from public.mobile_push_tokens
   where platform = p_platform and token = clean_token
   for update;

  if found and existing.user_id <> uid then
    -- Same physical device switched accounts (or guest upgraded to email account).
    -- Drop old account's queued notifications before rebinding the token.
    delete from public.mobile_push_jobs where token_id = existing.id;
  elsif not found
        and (select count(*) from public.mobile_push_tokens where user_id = uid) >= 10 then
    raise exception 'TOO_MANY_SUBSCRIPTIONS' using errcode = '22023';
  end if;

  insert into public.mobile_push_tokens (
    user_id, platform, token, apns_environment,
    rewards_enabled, continue_enabled, recommendations_enabled, include_adult,
    reward_time, timezone, next_reward_at, updated_at
  ) values (
    uid, p_platform, clean_token, env,
    coalesce(p_rewards, true), coalesce(p_continue, true), coalesce(p_recommendations, true), allow_adult,
    p_reward_time::time, zone,
    case when coalesce(p_rewards, true) then public._next_web_reward(zone, p_reward_time::time) end,
    now()
  )
  on conflict (platform, token) do update set
    user_id                 = excluded.user_id,
    apns_environment        = excluded.apns_environment,
    rewards_enabled         = excluded.rewards_enabled,
    continue_enabled        = excluded.continue_enabled,
    recommendations_enabled = excluded.recommendations_enabled,
    include_adult           = excluded.include_adult,
    reward_time             = excluded.reward_time,
    timezone                = excluded.timezone,
    next_reward_at          = case
      when not excluded.rewards_enabled then null
      when public.mobile_push_tokens.user_id <> excluded.user_id
        or public.mobile_push_tokens.reward_time <> excluded.reward_time
        or public.mobile_push_tokens.timezone <> excluded.timezone
        or public.mobile_push_tokens.next_reward_at is null
      then public._next_web_reward(excluded.timezone, excluded.reward_time)
      else public.mobile_push_tokens.next_reward_at
    end,
    updated_at              = now()
  returning * into saved;

  return json_build_object(
    'id', saved.id,
    'platform', saved.platform,
    'apns_environment', saved.apns_environment,
    'rewards_enabled', saved.rewards_enabled,
    'continue_enabled', saved.continue_enabled,
    'recommendations_enabled', saved.recommendations_enabled,
    'include_adult', saved.include_adult,
    'reward_time', to_char(saved.reward_time, 'HH24:MI'),
    'timezone', saved.timezone,
    'next_reward_at', saved.next_reward_at
  );
end;
$$;
revoke all on function public.save_mobile_push_token(text,text,text,boolean,boolean,boolean,boolean,text,text) from public, anon;
grant execute on function public.save_mobile_push_token(text,text,text,boolean,boolean,boolean,boolean,text,text) to authenticated;
