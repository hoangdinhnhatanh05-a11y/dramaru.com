-- Fix enqueue_web_push_reminders(): web_push_subscriptions has updated_at (no created_at column).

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
       and (s.updated_at <= now() - interval '15 minutes' or s.last_recommendation_at is not null)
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

revoke all on function public.enqueue_web_push_reminders() from public, anon, authenticated;
grant execute on function public.enqueue_web_push_reminders() to service_role;
