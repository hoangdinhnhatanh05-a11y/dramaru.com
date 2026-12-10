-- Upgrade mobile (APNs/FCM) and browser Web Push schedulers to 4 daily
-- prime-time notification slots in each viewer's local timezone:
--   1. morning (09:30–11:59): new releases & morning picks
--   2. lunch   (12:00–15:29): lunch-break picks / continue watching
--   3. dinner  (17:30–20:29): dinner-time top hits / continue watching (+ daily reward)
--   4. bedtime (20:30–22:45): pre-sleep binge series
-- Quiet hours: 22:45–09:30 local time. Minimum 2-hour spacing between content pushes.
-- Preserves 18+ title stripping on lock screens and complete 18+ exclusion on iOS & Web.

create or replace function public._push_daily_slot(p_local_time time) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_local_time >= time '09:30:00' and p_local_time < time '12:00:00' then 'morning'
    when p_local_time >= time '12:00:00' and p_local_time < time '15:30:00' then 'lunch'
    when p_local_time >= time '17:30:00' and p_local_time < time '20:30:00' then 'dinner'
    when p_local_time >= time '20:30:00' and p_local_time <= time '22:45:00' then 'bedtime'
    else null
  end;
$$;

revoke all on function public._push_daily_slot(time) from public, anon, authenticated;

-- ---------------------------------------------------------------- mobile push scheduler (4 daily slots)

create or replace function public.enqueue_mobile_push_reminders() returns void
language plpgsql security definer set search_path = '' as $$
declare
  due_token public.mobile_push_tokens;
  pick record;
  today date := public._today();
  v_local_ts timestamp;
  v_slot text;
  v_local_day text;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('mobile-push:scheduler', 0)) then return; end if;

  delete from public.mobile_push_jobs
   where status in ('sent', 'failed', 'canceled')
     and created_at < now() - interval '7 days';

  -- 1. Daily rewards (registered accounts only, at viewer's chosen local time, default 20:00).
  for due_token in
    select * from public.mobile_push_tokens
     where rewards_enabled and next_reward_at <= now()
     for update skip locked
  loop
    if public._is_registered_user(due_token.user_id)
       and not exists (
         select 1 from public.daily_checkins
          where user_id = due_token.user_id and day = today
       ) then
      insert into public.mobile_push_jobs (token_id, kind, dedupe_key, context, expires_at)
      values (
        due_token.id,
        'reward',
        'reward:' || today::text,
        jsonb_build_object('day', today),
        now() + interval '3 hours'
      )
      on conflict (token_id, dedupe_key) do nothing;
    end if;
    update public.mobile_push_tokens
       set next_reward_at = public._next_web_reward(due_token.timezone, due_token.reward_time)
     where id = due_token.id;
  end loop;

  -- 2. Continue watching: same-day 4h follow-up (stage 0) + 1d / 2d / 3d / 7d stages.
  --    18+ drama titles are stripped before queueing; iOS never receives 18+ reminders.
  insert into public.mobile_push_jobs (token_id, kind, dedupe_key, context, expires_at)
  select
    t.id,
    'continue',
    'continue:' || h.drama_id::text || ':' || extract(epoch from h.updated_at)::bigint::text || ':' || st.stage::text || 'd',
    jsonb_build_object(
      'drama_id', h.drama_id,
      'episode_number', h.episode_number,
      'watched_at', h.updated_at,
      'stage', st.stage,
      'slot', coalesce(public._push_daily_slot((now() at time zone t.timezone)::time), 'dinner'),
      'is_adult', (coalesce(d.age_rating, 16) >= 18),
      'title', case when coalesce(d.age_rating, 16) >= 18 then null else d.title end
    ),
    now() + interval '12 hours'
  from public.mobile_push_tokens t
  join lateral (
    select * from public.watch_history w
     where w.user_id = t.user_id
     order by w.updated_at desc
     limit 1
  ) h on true
  join public.dramas d on d.id = h.drama_id and d.is_published
  join public.episodes e on e.drama_id = d.id and e.episode_number = h.episode_number
  cross join lateral (
    select case
      when h.updated_at <= now() - interval '7 days' and h.updated_at > now() - interval '14 days' then 7
      when h.updated_at <= now() - interval '3 days' and h.updated_at > now() - interval '7 days' then 3
      when h.updated_at <= now() - interval '2 days' and h.updated_at > now() - interval '3 days' then 2
      when h.updated_at <= now() - interval '24 hours' and h.updated_at > now() - interval '2 days' then 1
      when h.updated_at <= now() - interval '4 hours' and h.updated_at > now() - interval '24 hours' then 0
      else null
    end as stage
  ) st
  where t.continue_enabled
    and st.stage is not null
    and public._is_registered_user(t.user_id)
    and (t.platform <> 'ios' or coalesce(d.age_rating, 16) < 18)
    and (now() at time zone t.timezone)::time between time '09:30' and time '22:45'
    and not exists (
      select 1 from public.mobile_push_jobs recent
       where recent.token_id = t.id
         and recent.kind in ('continue', 'recommendation', 'campaign')
         and recent.status in ('pending', 'sending', 'sent')
         and recent.created_at > now() - interval '2 hours'
    )
    and (
      h.episode_number < (select max(ep.episode_number) from public.episodes ep where ep.drama_id = d.id)
      or e.duration_seconds is null
      or h.position_seconds < greatest(e.duration_seconds - 3, 1)
    )
  on conflict (token_id, dedupe_key) do nothing;

  -- 3. Four daily prime-time slots (morning / lunch / dinner / bedtime) for registered AND guest devices.
  for due_token in
    select * from public.mobile_push_tokens t
     where t.recommendations_enabled
       and (t.created_at <= now() - interval '15 minutes' or t.last_recommendation_at is not null)
       and public._push_daily_slot((now() at time zone t.timezone)::time) is not null
       and not exists (
         select 1 from public.mobile_push_jobs same_slot
          where same_slot.token_id = t.id
            and same_slot.dedupe_key = 'slot:'
              || to_char((now() at time zone t.timezone)::date, 'YYYY-MM-DD')
              || ':'
              || public._push_daily_slot((now() at time zone t.timezone)::time)
       )
       and not exists (
         select 1 from public.mobile_push_jobs recent
          where recent.token_id = t.id
            and recent.kind in ('continue', 'recommendation', 'campaign')
            and recent.status in ('pending', 'sending', 'sent')
            and recent.created_at > now() - interval '2 hours'
       )
     for update skip locked
  loop
    v_local_ts := now() at time zone due_token.timezone;
    v_slot := public._push_daily_slot(v_local_ts::time);
    v_local_day := to_char(v_local_ts::date, 'YYYY-MM-DD');
    if v_slot is null then continue; end if;

    -- First pass: unseen dramas not recommended in the last 14 days, ranked per slot theme.
    select
      d.id,
      d.title,
      (coalesce(d.age_rating, 16) >= 18) as is_adult,
      (d.created_at > now() - interval '14 days') as is_new
      into pick
      from public.dramas d
     where d.is_published
       and exists (select 1 from public.episodes ep where ep.drama_id = d.id)
       and ((due_token.include_adult and due_token.platform <> 'ios') or coalesce(d.age_rating, 16) < 18)
       and not exists (
         select 1 from public.watch_history w
          where w.user_id = due_token.user_id and w.drama_id = d.id
       )
       and not exists (
         select 1 from public.mobile_push_jobs prev
          where prev.token_id = due_token.id
            and prev.kind = 'recommendation'
            and prev.context->>'drama_id' = d.id::text
            and prev.created_at > now() - interval '14 days'
       )
     order by
       case when v_slot = 'morning' then extract(epoch from d.created_at) else 0 end desc,
       case when v_slot = 'lunch' and d.created_at > now() - interval '21 days' then 1 else 0 end desc,
       case when v_slot = 'bedtime' and (select count(*) from public.episodes ep where ep.drama_id = d.id) >= 10 then 1 else 0 end desc,
       d.play_count desc,
       d.created_at desc
     limit 1;

    -- Fallback pass when catalog has been fully rotated within 14 days: avoid repeating within 24 hours.
    if not found then
      select
        d.id,
        d.title,
        (coalesce(d.age_rating, 16) >= 18) as is_adult,
        (d.created_at > now() - interval '14 days') as is_new
        into pick
        from public.dramas d
       where d.is_published
         and exists (select 1 from public.episodes ep where ep.drama_id = d.id)
         and ((due_token.include_adult and due_token.platform <> 'ios') or coalesce(d.age_rating, 16) < 18)
         and not exists (
           select 1 from public.mobile_push_jobs prev
            where prev.token_id = due_token.id
              and prev.kind = 'recommendation'
              and prev.context->>'drama_id' = d.id::text
              and prev.created_at > now() - interval '24 hours'
         )
       order by random()
       limit 1;
    end if;

    if found then
      insert into public.mobile_push_jobs (token_id, kind, dedupe_key, context, expires_at)
      values (
        due_token.id,
        'recommendation',
        'slot:' || v_local_day || ':' || v_slot,
        jsonb_build_object(
          'drama_id', pick.id,
          'is_adult', pick.is_adult,
          'title', case when pick.is_adult then null else pick.title end,
          'slot', v_slot,
          'is_new', pick.is_new
        ),
        now() + interval '4 hours'
      )
      on conflict (token_id, dedupe_key) do nothing;

      update public.mobile_push_tokens
         set last_recommendation_at = now()
       where id = due_token.id;
    end if;
  end loop;
end;
$$;

create or replace function public.claim_mobile_push_jobs(
  p_limit     integer default 10,
  p_platforms text[] default array['ios', 'android']
) returns json
language plpgsql security definer set search_path = '' as $$
declare
  result json;
  touched_campaigns uuid[];
  cid uuid;
begin
  with expired as (
    update public.mobile_push_jobs
       set status = 'canceled', claim_token = null
     where status in ('pending', 'sending') and expires_at <= now()
     returning campaign_id
  )
  select array_agg(distinct campaign_id) filter (where campaign_id is not null)
    into touched_campaigns from expired;

  with stale as (
    update public.mobile_push_jobs j
       set status = 'canceled', claim_token = null
      from public.mobile_push_tokens t
     where j.token_id = t.id
       and j.status in ('pending', 'sending')
       and (
         (j.kind = 'reward' and (
           not t.rewards_enabled
           or not public._is_registered_user(t.user_id)
           or j.context->>'day' <> public._today()::text
           or exists (select 1 from public.daily_checkins dc
                       where dc.user_id = t.user_id and dc.day = public._today())
         ))
         or (j.kind = 'continue' and (
           not t.continue_enabled
           or not public._is_registered_user(t.user_id)
           or not exists (
             select 1 from public.watch_history h
             join public.dramas d on d.id = h.drama_id and d.is_published
             where h.user_id = t.user_id
               and h.drama_id = (j.context->>'drama_id')::uuid
               and h.updated_at = (j.context->>'watched_at')::timestamptz
               and not exists (
                 select 1 from public.watch_history newer
                  where newer.user_id = t.user_id and newer.updated_at > h.updated_at
               )
           )
         ))
         or (j.kind = 'recommendation' and (
           not t.recommendations_enabled
           or not exists (
             select 1 from public.dramas d
              where d.id = (j.context->>'drama_id')::uuid and d.is_published
           )
         ))
         or (j.kind = 'campaign' and (
           not t.recommendations_enabled
           or exists (
             select 1 from public.push_campaigns c
              where c.id = j.campaign_id and c.status = 'canceled'
           )
         ))
       )
     returning j.campaign_id
  )
  select array_cat(coalesce(touched_campaigns, '{}'),
                   coalesce(array_agg(distinct campaign_id) filter (where campaign_id is not null), '{}'))
    into touched_campaigns from stale;

  if touched_campaigns is not null then
    foreach cid in array touched_campaigns loop
      perform public._refresh_campaign_status(cid);
    end loop;
  end if;

  update public.mobile_push_jobs
     set status = case when attempts >= 5 then 'failed' else 'pending' end,
         claim_token = null
   where status = 'sending' and locked_at < now() - interval '10 minutes';

  with candidates as (
    select j.id
      from public.mobile_push_jobs j
      join public.mobile_push_tokens t on t.id = j.token_id
     where j.status = 'pending'
       and j.available_at <= now()
       and j.attempts < 5
       and t.platform = any(coalesce(p_platforms, array['ios', 'android']))
       and (
         j.kind not in ('continue', 'recommendation')
         or (now() at time zone t.timezone)::time between time '09:30' and time '22:45'
       )
     order by (j.kind in ('test', 'campaign')) desc, j.created_at
     limit least(greatest(p_limit, 1), 50)
     for update of j skip locked
  ), claimed as (
    update public.mobile_push_jobs j
       set status = 'sending',
           attempts = attempts + 1,
           locked_at = now(),
           claim_token = gen_random_uuid()
      from candidates c
     where j.id = c.id
     returning j.*
  )
  select coalesce(json_agg(json_build_object(
    'id', j.id,
    'claim_token', j.claim_token,
    'campaign_id', j.campaign_id,
    'kind', j.kind,
    'context', j.context,
    'expires_at', j.expires_at,
    'user_id', t.user_id,
    'platform', t.platform,
    'token', t.token,
    'apns_environment', t.apns_environment
  )), '[]'::json) into result
  from claimed j
  join public.mobile_push_tokens t on t.id = j.token_id;

  return result;
end;
$$;

revoke all on function public.enqueue_mobile_push_reminders() from public, anon, authenticated;
revoke all on function public.claim_mobile_push_jobs(integer, text[]) from public, anon, authenticated;
grant execute on function public.enqueue_mobile_push_reminders() to service_role;
grant execute on function public.claim_mobile_push_jobs(integer, text[]) to service_role;

-- ---------------------------------------------------------------- browser Web Push scheduler (4 daily slots)

create or replace function public.enqueue_web_push_reminders() returns void
language plpgsql security definer set search_path = '' as $$
declare
  due_subscription public.web_push_subscriptions;
  pick record;
  today date := public._today();
  v_local_ts timestamp;
  v_slot text;
  v_local_day text;
begin
  if not pg_try_advisory_xact_lock(hashtextextended('web-push:scheduler', 0)) then return; end if;

  delete from public.web_push_jobs
   where status in ('sent', 'failed', 'canceled')
     and created_at < now() - interval '7 days';

  for due_subscription in
    select * from public.web_push_subscriptions
     where rewards_enabled and next_reward_at <= now()
     for update skip locked
  loop
    if not exists (select 1 from public.daily_checkins where user_id = due_subscription.user_id and day = today) then
      insert into public.web_push_jobs (subscription_id, kind, dedupe_key, context, expires_at)
      values (due_subscription.id, 'reward', 'reward:' || today::text, jsonb_build_object('day', today), now() + interval '2 hours')
      on conflict (subscription_id, dedupe_key) do nothing;
    end if;
    update public.web_push_subscriptions
       set next_reward_at = public._next_web_reward(due_subscription.timezone, due_subscription.reward_time)
     where id = due_subscription.id;
  end loop;

  insert into public.web_push_jobs (subscription_id, kind, dedupe_key, context, expires_at)
  select
    s.id,
    'continue',
    'continue:' || h.drama_id::text || ':' || extract(epoch from h.updated_at)::bigint::text || ':' || st.stage::text || 'd',
    jsonb_build_object(
      'drama_id', h.drama_id,
      'episode_number', h.episode_number,
      'watched_at', h.updated_at,
      'stage', st.stage,
      'slot', coalesce(public._push_daily_slot((now() at time zone s.timezone)::time), 'dinner'),
      'is_adult', (coalesce(d.age_rating, 16) >= 18),
      'title', case when coalesce(d.age_rating, 16) >= 18 then null else d.title end
    ),
    now() + interval '12 hours'
  from public.web_push_subscriptions s
  join lateral (
    select * from public.watch_history w where w.user_id = s.user_id order by w.updated_at desc limit 1
  ) h on true
  join public.dramas d on d.id = h.drama_id and d.is_published
  join public.episodes e on e.drama_id = d.id and e.episode_number = h.episode_number
  cross join lateral (
    select case
      when h.updated_at <= now() - interval '7 days' and h.updated_at > now() - interval '14 days' then 7
      when h.updated_at <= now() - interval '3 days' and h.updated_at > now() - interval '7 days' then 3
      when h.updated_at <= now() - interval '2 days' and h.updated_at > now() - interval '3 days' then 2
      when h.updated_at <= now() - interval '24 hours' and h.updated_at > now() - interval '2 days' then 1
      when h.updated_at <= now() - interval '4 hours' and h.updated_at > now() - interval '24 hours' then 0
      else null
    end as stage
  ) st
  where s.continue_enabled
    and st.stage is not null
    and (now() at time zone s.timezone)::time between time '09:30' and time '22:45'
    and not exists (
      select 1 from public.web_push_jobs recent
       where recent.subscription_id = s.id
         and recent.kind in ('continue', 'recommendation', 'campaign')
         and recent.status in ('pending', 'sending', 'sent')
         and recent.created_at > now() - interval '2 hours'
    )
    and (
      h.episode_number < (select max(ep.episode_number) from public.episodes ep where ep.drama_id = d.id)
      or e.duration_seconds is null
      or h.position_seconds < greatest(e.duration_seconds - 2, 1)
    )
  on conflict (subscription_id, dedupe_key) do nothing;

  for due_subscription in
    select * from public.web_push_subscriptions s
     where s.recommendations_enabled
       and (s.created_at <= now() - interval '15 minutes' or s.last_recommendation_at is not null)
       and public._push_daily_slot((now() at time zone s.timezone)::time) is not null
       and not exists (
         select 1 from public.web_push_jobs same_slot
          where same_slot.subscription_id = s.id
            and same_slot.dedupe_key = 'slot:'
              || to_char((now() at time zone s.timezone)::date, 'YYYY-MM-DD')
              || ':'
              || public._push_daily_slot((now() at time zone s.timezone)::time)
       )
       and not exists (
         select 1 from public.web_push_jobs recent
          where recent.subscription_id = s.id
            and recent.kind in ('continue', 'recommendation', 'campaign')
            and recent.status in ('pending', 'sending', 'sent')
            and recent.created_at > now() - interval '2 hours'
       )
     for update skip locked
  loop
    v_local_ts := now() at time zone due_subscription.timezone;
    v_slot := public._push_daily_slot(v_local_ts::time);
    v_local_day := to_char(v_local_ts::date, 'YYYY-MM-DD');
    if v_slot is null then continue; end if;

    select d.id, d.title, (d.created_at > now() - interval '14 days') as is_new
      into pick
      from public.dramas d
     where d.is_published
       and coalesce(d.age_rating, 16) < 18
       and exists (select 1 from public.episodes ep where ep.drama_id = d.id)
       and not exists (
         select 1 from public.watch_history w where w.user_id = due_subscription.user_id and w.drama_id = d.id
       )
       and not exists (
         select 1 from public.web_push_jobs prev
          where prev.subscription_id = due_subscription.id
            and prev.kind = 'recommendation'
            and prev.context->>'drama_id' = d.id::text
            and prev.created_at > now() - interval '14 days'
       )
     order by
       case when v_slot = 'morning' then extract(epoch from d.created_at) else 0 end desc,
       case when v_slot = 'lunch' and d.created_at > now() - interval '21 days' then 1 else 0 end desc,
       case when v_slot = 'bedtime' and (select count(*) from public.episodes ep where ep.drama_id = d.id) >= 10 then 1 else 0 end desc,
       d.play_count desc,
       d.created_at desc
     limit 1;

    if not found then
      select d.id, d.title, (d.created_at > now() - interval '14 days') as is_new
        into pick
        from public.dramas d
       where d.is_published
         and coalesce(d.age_rating, 16) < 18
         and exists (select 1 from public.episodes ep where ep.drama_id = d.id)
         and not exists (
           select 1 from public.web_push_jobs prev
            where prev.subscription_id = due_subscription.id
              and prev.kind = 'recommendation'
              and prev.context->>'drama_id' = d.id::text
              and prev.created_at > now() - interval '24 hours'
         )
       order by random()
       limit 1;
    end if;

    if found then
      insert into public.web_push_jobs (subscription_id, kind, dedupe_key, context, expires_at)
      values (
        due_subscription.id,
        'recommendation',
        'slot:' || v_local_day || ':' || v_slot,
        jsonb_build_object(
          'drama_id', pick.id,
          'is_adult', false,
          'title', pick.title,
          'slot', v_slot,
          'is_new', pick.is_new
        ),
        now() + interval '4 hours'
      )
      on conflict (subscription_id, dedupe_key) do nothing;

      update public.web_push_subscriptions
         set last_recommendation_at = now()
       where id = due_subscription.id;
    end if;
  end loop;
end;
$$;

create or replace function public.claim_web_push_jobs(p_limit integer default 5) returns json
language plpgsql security definer set search_path = '' as $$
declare
  result json;
  touched_campaigns uuid[];
  cid uuid;
begin
  with expired as (
    update public.web_push_jobs set status = 'canceled', claim_token = null
     where status in ('pending', 'sending') and expires_at <= now()
     returning campaign_id
  )
  select array_agg(distinct campaign_id) filter (where campaign_id is not null)
    into touched_campaigns from expired;

  with stale as (
    update public.web_push_jobs j set status = 'canceled', claim_token = null
      from public.web_push_subscriptions s
     where j.subscription_id = s.id and j.status in ('pending', 'sending') and (
       (j.kind = 'reward' and (
         not s.rewards_enabled
         or j.context->>'day' <> public._today()::text
         or exists (select 1 from public.daily_checkins dc where dc.user_id = s.user_id and dc.day = public._today())
       ))
       or (j.kind = 'continue' and (
         not s.continue_enabled
         or not exists (
           select 1 from public.watch_history h
           join public.dramas d on d.id = h.drama_id and d.is_published
           where h.user_id = s.user_id
             and h.drama_id = (j.context->>'drama_id')::uuid
             and h.updated_at = (j.context->>'watched_at')::timestamptz
             and not exists (select 1 from public.watch_history newer where newer.user_id = s.user_id and newer.updated_at > h.updated_at)
         )
       ))
       or (j.kind = 'recommendation' and (
         not s.recommendations_enabled
         or not exists (select 1 from public.dramas d where d.id = (j.context->>'drama_id')::uuid and d.is_published)
       ))
       or (j.kind = 'campaign' and (
         not s.recommendations_enabled
         or exists (select 1 from public.push_campaigns c where c.id = j.campaign_id and c.status = 'canceled')
       ))
     )
     returning j.campaign_id
  )
  select array_cat(coalesce(touched_campaigns, '{}'),
                   coalesce(array_agg(distinct campaign_id) filter (where campaign_id is not null), '{}'))
    into touched_campaigns from stale;

  if touched_campaigns is not null then
    foreach cid in array touched_campaigns loop
      perform public._refresh_campaign_status(cid);
    end loop;
  end if;

  update public.web_push_jobs
     set status = case when attempts >= 5 then 'failed' else 'pending' end, claim_token = null
   where status = 'sending' and locked_at < now() - interval '10 minutes';

  with candidates as (
    select j.id from public.web_push_jobs j
      join public.web_push_subscriptions s on s.id = j.subscription_id
     where j.status = 'pending' and j.available_at <= now() and j.attempts < 5
       and (j.kind not in ('continue', 'recommendation') or (now() at time zone s.timezone)::time between time '09:30' and time '22:45')
     order by (j.kind in ('test', 'campaign')) desc, j.created_at
     limit least(greatest(p_limit, 1), 25)
     for update of j skip locked
  ), claimed as (
    update public.web_push_jobs j
       set status = 'sending', attempts = attempts + 1, locked_at = now(), claim_token = gen_random_uuid()
      from candidates c where j.id = c.id returning j.*
  )
  select coalesce(json_agg(json_build_object(
    'id', j.id, 'claim_token', j.claim_token, 'campaign_id', j.campaign_id, 'kind', j.kind,
    'context', j.context, 'expires_at', j.expires_at, 'user_id', s.user_id,
    'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth_key
  )), '[]'::json) into result
  from claimed j join public.web_push_subscriptions s on s.id = j.subscription_id;

  return result;
end;
$$;

revoke all on function public.enqueue_web_push_reminders() from public, anon, authenticated;
revoke all on function public.claim_web_push_jobs(integer) from public, anon, authenticated;
grant execute on function public.enqueue_web_push_reminders() to service_role;
grant execute on function public.claim_web_push_jobs(integer) to service_role;
