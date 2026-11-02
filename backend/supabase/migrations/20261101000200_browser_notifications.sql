-- Opt-in browser subscriptions and a private delivery queue. Never expose push credentials.
create table public.web_push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique check (char_length(endpoint) <= 2048),
  p256dh text not null,
  auth_key text not null,
  rewards_enabled boolean not null default false,
  continue_enabled boolean not null default false,
  reward_time time not null default '20:00',
  timezone text not null default 'UTC',
  next_reward_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.web_push_subscriptions enable row level security;
revoke all on public.web_push_subscriptions from public, anon, authenticated;
grant select on public.web_push_subscriptions to service_role;

create table public.web_push_jobs (
  id uuid primary key default gen_random_uuid(),
  subscription_id uuid not null references public.web_push_subscriptions(id) on delete cascade,
  kind text not null check (kind in ('reward','continue','test')),
  dedupe_key text not null,
  context jsonb not null default '{}',
  status text not null default 'pending' check (status in ('pending','sending','sent','failed','canceled')),
  attempts integer not null default 0,
  available_at timestamptz not null default now(),
  expires_at timestamptz not null default now() + interval '1 day',
  locked_at timestamptz,
  claim_token uuid,
  sent_at timestamptz,
  last_error_code integer,
  created_at timestamptz not null default now(),
  unique(subscription_id,dedupe_key)
);
create index web_push_jobs_pending_idx on public.web_push_jobs(available_at) where status='pending';
alter table public.web_push_jobs enable row level security;
revoke all on public.web_push_jobs from public, anon, authenticated;
grant select on public.web_push_jobs to service_role;

create function public._next_web_reward(p_zone text,p_time time) returns timestamptz
language sql stable set search_path='' as $$
  select case when ((now() at time zone p_zone)::date+p_time) at time zone p_zone > now()
    then ((now() at time zone p_zone)::date+p_time) at time zone p_zone
    else (((now() at time zone p_zone)::date+1)+p_time) at time zone p_zone end
$$;
revoke all on function public._next_web_reward(text,time) from public,anon,authenticated;

create function public.get_web_push_preferences(p_endpoint text) returns json
language sql stable security definer set search_path='' as $$
  select json_build_object('id',id,'rewards_enabled',rewards_enabled,'continue_enabled',continue_enabled,
    'reward_time',to_char(reward_time,'HH24:MI'),'timezone',timezone,'next_reward_at',next_reward_at)
  from public.web_push_subscriptions where endpoint=p_endpoint and user_id=auth.uid()
$$;

create function public.save_web_push_subscription(p_endpoint text,p_p256dh text,p_auth text,
  p_rewards boolean default false,p_continue boolean default false,p_reward_time text default '20:00',p_timezone text default 'UTC')
returns json language plpgsql security definer set search_path='' as $$
declare
  uid uuid := public._require_user();
  old public.web_push_subscriptions;
begin
  if not exists(select 1 from auth.users where id=uid and not is_anonymous and email_confirmed_at is not null) then
    raise exception 'ACCOUNT_REQUIRED';
  end if;
  if p_endpoint is null or char_length(p_endpoint)>2048 or p_endpoint ~ '[^ -~]'
     or p_endpoint !~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]+\.notify\.windows\.com)/' then
    raise exception 'BAD_PUSH_ENDPOINT';
  end if;
  if p_p256dh is null or p_p256dh !~ '^[A-Za-z0-9_-]{87}=?$'
     or p_auth is null or p_auth !~ '^[A-Za-z0-9_-]{22}(==)?$' then raise exception 'BAD_PUSH_KEYS'; end if;
  if p_reward_time is null or p_reward_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
     or not exists(select 1 from pg_timezone_names where name=p_timezone) then raise exception 'BAD_REMINDER_TIME'; end if;
  perform pg_advisory_xact_lock(hashtextextended('web-push-user:'||uid::text,0));
  perform pg_advisory_xact_lock(hashtextextended('web-push:'||p_endpoint,0));
  select * into old from public.web_push_subscriptions where endpoint=p_endpoint for update;
  if found and old.user_id<>uid then
    -- The same browser may switch accounts. Require possession of both subscription keys.
    if old.p256dh<>p_p256dh or old.auth_key<>p_auth then raise exception 'SUBSCRIPTION_CONFLICT'; end if;
    delete from public.web_push_subscriptions where id=old.id;
  end if;
  if not exists(select 1 from public.web_push_subscriptions where endpoint=p_endpoint)
     and (select count(*) from public.web_push_subscriptions where user_id=uid)>=10 then
    raise exception 'TOO_MANY_SUBSCRIPTIONS';
  end if;
  insert into public.web_push_subscriptions(user_id,endpoint,p256dh,auth_key,rewards_enabled,continue_enabled,reward_time,timezone,next_reward_at)
  values(uid,p_endpoint,p_p256dh,p_auth,coalesce(p_rewards,false),coalesce(p_continue,false),p_reward_time::time,p_timezone,
    case when p_rewards then public._next_web_reward(p_timezone,p_reward_time::time) end)
  on conflict(endpoint) do update set p256dh=excluded.p256dh,auth_key=excluded.auth_key,
    rewards_enabled=excluded.rewards_enabled,continue_enabled=excluded.continue_enabled,
    reward_time=excluded.reward_time,timezone=excluded.timezone,next_reward_at=excluded.next_reward_at,updated_at=now();
  return public.get_web_push_preferences(p_endpoint);
end;
$$;

create function public.remove_web_push_subscription(p_endpoint text) returns void
language sql security definer set search_path='' as $$
  delete from public.web_push_subscriptions where endpoint=p_endpoint and user_id=auth.uid()
$$;

create function public.request_web_push_test(p_endpoint text) returns uuid
language plpgsql security definer set search_path='' as $$
declare
  sid uuid; job uuid;
begin
  select id into sid from public.web_push_subscriptions where endpoint=p_endpoint and user_id=auth.uid() for update;
  if sid is null then raise exception 'SUBSCRIPTION_NOT_FOUND'; end if;
  if exists(select 1 from public.web_push_jobs where subscription_id=sid and kind='test' and created_at>now()-interval '1 minute') then
    raise exception 'TOO_MANY_REQUESTS';
  end if;
  insert into public.web_push_jobs(subscription_id,kind,dedupe_key,expires_at)
  values(sid,'test',gen_random_uuid()::text,now()+interval '5 minutes') returning id into job;
  return job;
end;
$$;

create function public.enqueue_web_push_reminders() returns void
language plpgsql security definer set search_path='' as $$
declare
  due_subscription public.web_push_subscriptions;
  today date := public._today();
begin
  if not pg_try_advisory_xact_lock(hashtextextended('web-push:scheduler',0)) then return; end if;
  delete from public.web_push_jobs where status in ('sent','failed','canceled') and created_at<now()-interval '7 days';
  for due_subscription in select * from public.web_push_subscriptions where rewards_enabled and next_reward_at<=now() for update skip locked loop
    if not exists(select 1 from public.daily_checkins where user_id=due_subscription.user_id and day=today) then
      insert into public.web_push_jobs(subscription_id,kind,dedupe_key,context,expires_at)
      values(due_subscription.id,'reward','reward:'||today::text,jsonb_build_object('day',today),now()+interval '1 hour')
      on conflict(subscription_id,dedupe_key) do nothing;
    end if;
    update public.web_push_subscriptions set next_reward_at=public._next_web_reward(due_subscription.timezone,due_subscription.reward_time) where id=due_subscription.id;
  end loop;

  insert into public.web_push_jobs(subscription_id,kind,dedupe_key,context)
  select s.id,'continue','continue:'||h.drama_id::text||':'||extract(epoch from h.updated_at)::text,
    jsonb_build_object('drama_id',h.drama_id,'episode_number',h.episode_number,'watched_at',h.updated_at)
  from public.web_push_subscriptions s
  join lateral (select * from public.watch_history w where w.user_id=s.user_id order by w.updated_at desc limit 1) h on true
  join public.dramas d on d.id=h.drama_id and d.is_published
  join public.episodes e on e.drama_id=d.id and e.episode_number=h.episode_number
  where s.continue_enabled and h.updated_at<now()-interval '24 hours' and h.updated_at>now()-interval '7 days'
    and (now() at time zone s.timezone)::time between time '10:00' and time '20:59:59'
    and (h.episode_number<(select max(episode_number) from public.episodes where drama_id=d.id)
      or e.duration_seconds is null or h.position_seconds<greatest(e.duration_seconds-2,1))
  on conflict(subscription_id,dedupe_key) do nothing;
end;
$$;

create function public.claim_web_push_jobs(p_limit integer default 5) returns json
language plpgsql security definer set search_path='' as $$
declare result json;
begin
  update public.web_push_jobs set status='canceled',claim_token=null where status in ('pending','sending') and expires_at<=now();
  update public.web_push_jobs j set status='canceled',claim_token=null
  from public.web_push_subscriptions s where j.subscription_id=s.id and j.status in ('pending','sending') and (
    (j.kind='reward' and (not s.rewards_enabled or j.context->>'day'<>public._today()::text or
      exists(select 1 from public.daily_checkins where user_id=s.user_id and day=public._today()))) or
    (j.kind='continue' and (not s.continue_enabled or not exists(
      select 1 from public.watch_history h join public.dramas d on d.id=h.drama_id and d.is_published
      where h.user_id=s.user_id and h.drama_id=(j.context->>'drama_id')::uuid
        and h.updated_at=(j.context->>'watched_at')::timestamptz
        and not exists(select 1 from public.watch_history newer where newer.user_id=s.user_id and newer.updated_at>h.updated_at))))
  );
  update public.web_push_jobs set status=case when attempts>=5 then 'failed' else 'pending' end,claim_token=null
    where status='sending' and locked_at<now()-interval '10 minutes';
  with candidates as (
    select j.id from public.web_push_jobs j join public.web_push_subscriptions s on s.id=j.subscription_id
    where j.status='pending' and j.available_at<=now() and j.attempts<5
      and (j.kind<>'continue' or (now() at time zone s.timezone)::time between time '10:00' and time '20:59:59')
    order by j.created_at limit least(greatest(p_limit,1),10) for update of j skip locked
  ), claimed as (
    update public.web_push_jobs j set status='sending',attempts=attempts+1,locked_at=now(),claim_token=gen_random_uuid()
    from candidates c where j.id=c.id returning j.*
  )
  select coalesce(json_agg(json_build_object('id',j.id,'claim_token',j.claim_token,'kind',j.kind,'context',j.context,'expires_at',j.expires_at,
    'user_id',s.user_id,'endpoint',s.endpoint,'p256dh',s.p256dh,'auth',s.auth_key)), '[]'::json) into result
  from claimed j join public.web_push_subscriptions s on s.id=j.subscription_id;
  return result;
end;
$$;

create function public.finish_web_push_job(p_id uuid,p_claim_token uuid,p_success boolean,p_http_status integer default 0)
returns void language plpgsql security definer set search_path='' as $$
declare job public.web_push_jobs;
begin
  select * into job from public.web_push_jobs where id=p_id and status='sending' and claim_token=p_claim_token for update;
  if not found then return; end if;
  if p_http_status in (404,410) then
    delete from public.web_push_subscriptions where id=job.subscription_id;
    return;
  end if;
  update public.web_push_jobs set status=case when p_success then 'sent'
      when attempts>=5 or (p_http_status between 400 and 499 and p_http_status<>429) then 'failed' else 'pending' end,
    sent_at=case when p_success then now() else null end,
    available_at=now()+make_interval(secs=>least(3600,60*power(2,least(attempts-1,6)))::integer),
    claim_token=null,locked_at=null,last_error_code=case when p_success then null else p_http_status end
    where id=p_id;
end;
$$;

revoke all on function public.get_web_push_preferences(text) from public,anon;
revoke all on function public.save_web_push_subscription(text,text,text,boolean,boolean,text,text) from public,anon;
revoke all on function public.remove_web_push_subscription(text) from public,anon;
revoke all on function public.request_web_push_test(text) from public,anon;
grant execute on function public.get_web_push_preferences(text) to authenticated;
grant execute on function public.save_web_push_subscription(text,text,text,boolean,boolean,text,text) to authenticated;
grant execute on function public.remove_web_push_subscription(text) to authenticated;
grant execute on function public.request_web_push_test(text) to authenticated;
revoke all on function public.enqueue_web_push_reminders() from public,anon,authenticated;
revoke all on function public.claim_web_push_jobs(integer) from public,anon,authenticated;
revoke all on function public.finish_web_push_job(uuid,uuid,boolean,integer) from public,anon,authenticated;
grant execute on function public.enqueue_web_push_reminders() to service_role;
grant execute on function public.claim_web_push_jobs(integer) to service_role;
grant execute on function public.finish_web_push_job(uuid,uuid,boolean,integer) to service_role;
