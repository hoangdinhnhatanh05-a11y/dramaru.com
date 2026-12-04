-- Mobile Remote Push (APNs + FCM), automatic recommendations/continue-watching
-- cadence (1d / 3d / 7d with title + episode, masking 18+ titles on lock screen),
-- and admin-triggered push campaigns across iOS, Android, and Web Push.
--
-- Security & privacy invariants:
--   * Raw device tokens and push queues are private (RLS enabled, revoked from
--     public/anon/authenticated; only SECURITY DEFINER RPCs and service_role).
--   * Every admin_* RPC checks public.is_admin() (which enforces MFA aal2).
--   * iOS tokens never store include_adult = true and never receive 18+ dramas.
--   * 18+ drama titles are never placed into queued job context payloads.

-- ---------------------------------------------------------------- tables

create table if not exists public.mobile_push_tokens (
  id                      uuid primary key default gen_random_uuid(),
  user_id                 uuid not null references auth.users(id) on delete cascade,
  platform                text not null check (platform in ('ios', 'android')),
  token                   text not null check (char_length(token) between 20 and 4096),
  apns_environment        text not null default 'production'
                            check (apns_environment in ('production', 'sandbox')),
  rewards_enabled         boolean not null default true,
  continue_enabled        boolean not null default true,
  recommendations_enabled boolean not null default true,
  include_adult           boolean not null default false,
  reward_time             time not null default '20:00',
  timezone                text not null default 'Europe/Moscow',
  next_reward_at          timestamptz,
  last_recommendation_at  timestamptz,
  created_at              timestamptz not null default now(),
  updated_at              timestamptz not null default now(),
  unique (platform, token)
);
create index if not exists mobile_push_tokens_user_idx
  on public.mobile_push_tokens (user_id);
alter table public.mobile_push_tokens enable row level security;
revoke all on public.mobile_push_tokens from public, anon, authenticated;
grant select on public.mobile_push_tokens to service_role;

create table if not exists public.push_campaigns (
  id           uuid primary key default gen_random_uuid(),
  title        text not null check (char_length(btrim(title)) between 1 and 120),
  body         text not null check (char_length(btrim(body)) between 1 and 300),
  drama_id     uuid references public.dramas(id) on delete set null,
  is_adult     boolean not null default false,
  audience     text not null default 'all'
                 check (audience in ('all', 'ios', 'android', 'web')),
  status       text not null default 'queued'
                 check (status in ('queued', 'sent', 'canceled')),
  target_count integer not null default 0 check (target_count >= 0),
  created_by   uuid,
  created_at   timestamptz not null default now(),
  canceled_at  timestamptz
);
alter table public.push_campaigns enable row level security;
revoke all on public.push_campaigns from public, anon, authenticated;
grant select on public.push_campaigns to service_role;

create table if not exists public.mobile_push_jobs (
  id                uuid primary key default gen_random_uuid(),
  token_id          uuid not null references public.mobile_push_tokens(id) on delete cascade,
  campaign_id       uuid references public.push_campaigns(id) on delete set null,
  kind              text not null
                      check (kind in ('reward', 'continue', 'recommendation', 'campaign', 'test')),
  dedupe_key        text not null,
  context           jsonb not null default '{}',
  status            text not null default 'pending'
                      check (status in ('pending', 'sending', 'sent', 'failed', 'canceled')),
  attempts          integer not null default 0,
  available_at      timestamptz not null default now(),
  expires_at        timestamptz not null default now() + interval '1 day',
  locked_at         timestamptz,
  claim_token       uuid,
  sent_at           timestamptz,
  last_error_code   integer,
  last_error_reason text,
  created_at        timestamptz not null default now(),
  unique (token_id, dedupe_key)
);
create index if not exists mobile_push_jobs_pending_idx
  on public.mobile_push_jobs (available_at) where status = 'pending';
create index if not exists mobile_push_jobs_campaign_idx
  on public.mobile_push_jobs (campaign_id) where campaign_id is not null;
alter table public.mobile_push_jobs enable row level security;
revoke all on public.mobile_push_jobs from public, anon, authenticated;
grant select on public.mobile_push_jobs to service_role;

-- Extend Web Push tables with recommendations & campaign linkage.
alter table public.web_push_subscriptions
  add column if not exists recommendations_enabled boolean not null default true,
  add column if not exists last_recommendation_at  timestamptz;

alter table public.web_push_jobs
  add column if not exists campaign_id uuid references public.push_campaigns(id) on delete set null;

create index if not exists web_push_jobs_campaign_idx
  on public.web_push_jobs (campaign_id) where campaign_id is not null;

do $$
declare
  c record;
begin
  for c in
    select conname
    from pg_constraint
    where conrelid = 'public.web_push_jobs'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) like '%kind%'
  loop
    execute format('alter table public.web_push_jobs drop constraint %I', c.conname);
  end loop;
end $$;

alter table public.web_push_jobs
  add constraint web_push_jobs_kind_check
  check (kind in ('reward', 'continue', 'recommendation', 'campaign', 'test'));

-- ---------------------------------------------------------------- small metadata additions

-- Include updated_at so mobile apps can seed local reminders accurately from server history.
create or replace function public.get_continue_watching() returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(json_build_object(
           'drama_meta', public._drama_meta(d),
           'episode_number', h.episode_number,
           'position_seconds', h.position_seconds,
           'updated_at', h.updated_at) order by h.updated_at desc), '[]'::json)
  from public.watch_history h
  join public.dramas d on d.id = h.drama_id and d.is_published
  where h.user_id = auth.uid()
    and h.drama_id in (select drama_id from public.watch_history
                       where user_id = auth.uid() order by updated_at desc limit 20)
$$;

-- Include age_rating so /admin/ push composer can warn about 18+ lock-screen masking.
create or replace function public.admin_list_dramas() returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  return coalesce(
    (select json_agg(t order by t.sort_order, t.created_at)
     from (
       select d.id, d.title, d.description, d.cover_url, d.orientation, d.free_episodes,
              d.episode_price, d.tags, d.sections, d.is_published, d.sort_order,
              d.age_rating, d.created_at,
              (select count(*) from public.episodes e where e.drama_id = d.id)::int as episode_count,
              (select max(e.episode_number) from public.episodes e where e.drama_id = d.id) as last_episode,
              (select min(e.video_path) from public.episodes e where e.drama_id = d.id) as sample_video_path
       from public.dramas d
     ) t),
    '[]'::json);
end;
$$;
revoke execute on function public.admin_list_dramas() from public, anon;
grant execute on function public.admin_list_dramas() to authenticated;

-- ---------------------------------------------------------------- internal helpers

create or replace function public._refresh_campaign_status(p_campaign_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_campaign_id is null then return; end if;
  update public.push_campaigns c
     set status = 'sent'
   where c.id = p_campaign_id
     and c.status = 'queued'
     and not exists (
       select 1 from public.mobile_push_jobs mj
       where mj.campaign_id = c.id and mj.status in ('pending', 'sending')
     )
     and not exists (
       select 1 from public.web_push_jobs wj
       where wj.campaign_id = c.id and wj.status in ('pending', 'sending')
     );
end;
$$;
revoke all on function public._refresh_campaign_status(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- mobile push user RPCs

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
    if clean_token !~ '^[0-9a-fA-F]{64,512}$' then
      raise exception 'BAD_PUSH_TOKEN' using errcode = '22023';
    end if;
    clean_token := lower(clean_token);
  else
    if char_length(clean_token) > 4096 or clean_token !~ '^[A-Za-z0-9:_-]{20,4096}$' then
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

create or replace function public.remove_mobile_push_token(p_platform text, p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from public.mobile_push_tokens
   where platform = p_platform
     and token = case when p_platform = 'ios' then lower(btrim(p_token)) else btrim(p_token) end
     and user_id = auth.uid()
$$;

create or replace function public.request_mobile_push_test(p_platform text, p_token text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  tid uuid;
  job uuid;
  clean_token text := case when p_platform = 'ios' then lower(btrim(coalesce(p_token, ''))) else btrim(coalesce(p_token, '')) end;
begin
  perform public._require_user();
  select id into tid
    from public.mobile_push_tokens
   where platform = p_platform and token = clean_token and user_id = auth.uid()
   for update;
  if tid is null then raise exception 'SUBSCRIPTION_NOT_FOUND'; end if;
  if exists (
    select 1 from public.mobile_push_jobs
     where token_id = tid and kind = 'test' and created_at > now() - interval '1 minute'
  ) then
    raise exception 'TOO_MANY_REQUESTS';
  end if;
  insert into public.mobile_push_jobs (token_id, kind, dedupe_key, expires_at)
  values (tid, 'test', gen_random_uuid()::text, now() + interval '5 minutes')
  returning id into job;
  return job;
end;
$$;

revoke all on function public.save_mobile_push_token(text,text,text,boolean,boolean,boolean,boolean,text,text) from public, anon;
revoke all on function public.remove_mobile_push_token(text,text) from public, anon;
revoke all on function public.request_mobile_push_test(text,text) from public, anon;
grant execute on function public.save_mobile_push_token(text,text,text,boolean,boolean,boolean,boolean,text,text) to authenticated;
grant execute on function public.remove_mobile_push_token(text,text) to authenticated;
grant execute on function public.request_mobile_push_test(text,text) to authenticated;

-- ---------------------------------------------------------------- mobile push worker RPCs

create or replace function public.enqueue_mobile_push_reminders() returns void
language plpgsql security definer set search_path = '' as $$
declare
  due_token public.mobile_push_tokens;
  pick record;
  today date := public._today();
begin
  if not pg_try_advisory_xact_lock(hashtextextended('mobile-push:scheduler', 0)) then return; end if;

  delete from public.mobile_push_jobs
   where status in ('sent', 'failed', 'canceled')
     and created_at < now() - interval '7 days';

  -- 1. Daily rewards (registered accounts only).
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
        now() + interval '2 hours'
      )
      on conflict (token_id, dedupe_key) do nothing;
    end if;
    update public.mobile_push_tokens
       set next_reward_at = public._next_web_reward(due_token.timezone, due_token.reward_time)
     where id = due_token.id;
  end loop;

  -- 2. Continue watching: stages at day 1, day 3, and day 7 (one stage per window,
  --    avoiding burst spam). 18+ drama titles are stripped before queueing.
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
      'is_adult', (coalesce(d.age_rating, 16) >= 18),
      'title', case when coalesce(d.age_rating, 16) >= 18 then null else d.title end
    ),
    now() + interval '1 day'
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
      when h.updated_at <= now() - interval '7 days' and h.updated_at > now() - interval '10 days' then 7
      when h.updated_at <= now() - interval '3 days' and h.updated_at > now() - interval '7 days' then 3
      when h.updated_at <= now() - interval '24 hours' and h.updated_at > now() - interval '3 days' then 1
      else null
    end as stage
  ) st
  where t.continue_enabled
    and st.stage is not null
    and public._is_registered_user(t.user_id)
    and (t.platform <> 'ios' or coalesce(d.age_rating, 16) < 18)
    and (now() at time zone t.timezone)::time between time '10:00' and time '20:59:59'
    and (
      h.episode_number < (select max(ep.episode_number) from public.episodes ep where ep.drama_id = d.id)
      or e.duration_seconds is null
      or h.position_seconds < greatest(e.duration_seconds - 3, 1)
    )
  on conflict (token_id, dedupe_key) do nothing;

  -- 3. Movie recommendations / new releases: every 2 days (registered AND guests).
  for due_token in
    select * from public.mobile_push_tokens t
     where t.recommendations_enabled
       and (t.last_recommendation_at is null or t.last_recommendation_at <= now() - interval '2 days')
       and (t.created_at <= now() - interval '12 hours' or t.last_recommendation_at is not null)
       and (now() at time zone t.timezone)::time between time '10:00' and time '20:59:59'
       and not exists (
         select 1 from public.mobile_push_jobs recent
          where recent.token_id = t.id
            and recent.kind in ('continue', 'recommendation', 'campaign')
            and recent.created_at > now() - interval '12 hours'
       )
     for update skip locked
  loop
    select d.id, d.title, (coalesce(d.age_rating, 16) >= 18) as is_adult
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
            and prev.created_at > now() - interval '30 days'
       )
     order by (d.created_at > now() - interval '14 days') desc, d.play_count desc, d.created_at desc
     limit 1;

    if found then
      insert into public.mobile_push_jobs (token_id, kind, dedupe_key, context, expires_at)
      values (
        due_token.id,
        'recommendation',
        'reco:' || pick.id::text || ':' || to_char(today, 'YYYY-MM-DD'),
        jsonb_build_object(
          'drama_id', pick.id,
          'is_adult', pick.is_adult,
          'title', case when pick.is_adult then null else pick.title end
        ),
        now() + interval '1 day'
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
  -- Cancel expired jobs.
  with expired as (
    update public.mobile_push_jobs
       set status = 'canceled', claim_token = null
     where status in ('pending', 'sending') and expires_at <= now()
     returning campaign_id
  )
  select array_agg(distinct campaign_id) filter (where campaign_id is not null)
    into touched_campaigns from expired;

  -- Cancel stale jobs (disabled pref, already claimed bonus, resumed watch, canceled campaign).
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

  -- Reclaim stalled leases.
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
         or (now() at time zone t.timezone)::time between time '10:00' and time '20:59:59'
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

create or replace function public.finish_mobile_push_job(
  p_id           uuid,
  p_claim_token  uuid,
  p_success      boolean,
  p_http_status  integer default 0,
  p_reason       text default null,
  p_remove_token boolean default false
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  job public.mobile_push_jobs;
  terminal boolean;
begin
  select * into job
    from public.mobile_push_jobs
   where id = p_id and status = 'sending' and claim_token = p_claim_token
   for update;
  if not found then return; end if;

  if coalesce(p_remove_token, false) or p_http_status in (404, 410) then
    delete from public.mobile_push_tokens where id = job.token_id;
    perform public._refresh_campaign_status(job.campaign_id);
    return;
  end if;

  terminal := p_success
    or job.attempts >= 5
    or (p_http_status between 400 and 499 and p_http_status <> 429);

  update public.mobile_push_jobs
     set status = case when p_success then 'sent' when terminal then 'failed' else 'pending' end,
         sent_at = case when p_success then now() else null end,
         available_at = now() + make_interval(secs => least(3600, 60 * power(2, least(job.attempts - 1, 6)))::integer),
         claim_token = null,
         locked_at = null,
         last_error_code = case when p_success then null else p_http_status end,
         last_error_reason = case when p_success then null else left(coalesce(p_reason, ''), 120) end
   where id = p_id;

  if terminal then
    perform public._refresh_campaign_status(job.campaign_id);
  end if;
end;
$$;

revoke all on function public.enqueue_mobile_push_reminders() from public, anon, authenticated;
revoke all on function public.claim_mobile_push_jobs(integer, text[]) from public, anon, authenticated;
revoke all on function public.finish_mobile_push_job(uuid, uuid, boolean, integer, text, boolean) from public, anon, authenticated;
grant execute on function public.enqueue_mobile_push_reminders() to service_role;
grant execute on function public.claim_mobile_push_jobs(integer, text[]) to service_role;
grant execute on function public.finish_mobile_push_job(uuid, uuid, boolean, integer, text, boolean) to service_role;

-- ---------------------------------------------------------------- Web Push upgrades (recommendations, titles, campaigns)

create or replace function public.get_web_push_preferences(p_endpoint text) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'id', id,
    'rewards_enabled', rewards_enabled,
    'continue_enabled', continue_enabled,
    'recommendations_enabled', recommendations_enabled,
    'reward_time', to_char(reward_time, 'HH24:MI'),
    'timezone', timezone,
    'next_reward_at', next_reward_at
  )
  from public.web_push_subscriptions
  where endpoint = p_endpoint and user_id = auth.uid()
$$;

drop function if exists public.save_web_push_subscription(text,text,text,boolean,boolean,text,text);
create function public.save_web_push_subscription(
  p_endpoint        text,
  p_p256dh          text,
  p_auth            text,
  p_rewards         boolean default true,
  p_continue        boolean default true,
  p_reward_time     text default '20:00',
  p_timezone        text default 'UTC',
  p_recommendations boolean default true
) returns json
language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := public._require_user();
  old public.web_push_subscriptions;
begin
  if not exists(select 1 from auth.users where id = uid and not is_anonymous and email_confirmed_at is not null) then
    raise exception 'ACCOUNT_REQUIRED';
  end if;
  if p_endpoint is null or char_length(p_endpoint) > 2048 or p_endpoint ~ '[^ -~]'
     or p_endpoint !~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9-]+\.notify\.windows\.com)/' then
    raise exception 'BAD_PUSH_ENDPOINT';
  end if;
  if p_p256dh is null or p_p256dh !~ '^[A-Za-z0-9_-]{87}=?$'
     or p_auth is null or p_auth !~ '^[A-Za-z0-9_-]{22}(==)?$' then
    raise exception 'BAD_PUSH_KEYS';
  end if;
  if p_reward_time is null or p_reward_time !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
     or not exists(select 1 from pg_timezone_names where name = p_timezone) then
    raise exception 'BAD_REMINDER_TIME';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('web-push-user:' || uid::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('web-push:' || p_endpoint, 0));
  select * into old from public.web_push_subscriptions where endpoint = p_endpoint for update;
  if found and old.user_id <> uid then
    if old.p256dh <> p_p256dh or old.auth_key <> p_auth then raise exception 'SUBSCRIPTION_CONFLICT'; end if;
    delete from public.web_push_subscriptions where id = old.id;
  end if;
  if not exists(select 1 from public.web_push_subscriptions where endpoint = p_endpoint)
     and (select count(*) from public.web_push_subscriptions where user_id = uid) >= 10 then
    raise exception 'TOO_MANY_SUBSCRIPTIONS';
  end if;
  insert into public.web_push_subscriptions(
    user_id, endpoint, p256dh, auth_key,
    rewards_enabled, continue_enabled, recommendations_enabled,
    reward_time, timezone, next_reward_at
  ) values (
    uid, p_endpoint, p_p256dh, p_auth,
    coalesce(p_rewards, true), coalesce(p_continue, true), coalesce(p_recommendations, true),
    p_reward_time::time, p_timezone,
    case when coalesce(p_rewards, true) then public._next_web_reward(p_timezone, p_reward_time::time) end
  )
  on conflict (endpoint) do update set
    p256dh = excluded.p256dh,
    auth_key = excluded.auth_key,
    rewards_enabled = excluded.rewards_enabled,
    continue_enabled = excluded.continue_enabled,
    recommendations_enabled = excluded.recommendations_enabled,
    reward_time = excluded.reward_time,
    timezone = excluded.timezone,
    next_reward_at = excluded.next_reward_at,
    updated_at = now();
  return public.get_web_push_preferences(p_endpoint);
end;
$$;
revoke all on function public.save_web_push_subscription(text,text,text,boolean,boolean,text,text,boolean) from public, anon;
grant execute on function public.save_web_push_subscription(text,text,text,boolean,boolean,text,text,boolean) to authenticated;

create or replace function public.enqueue_web_push_reminders() returns void
language plpgsql security definer set search_path = '' as $$
declare
  due_subscription public.web_push_subscriptions;
  pick record;
  today date := public._today();
begin
  if not pg_try_advisory_xact_lock(hashtextextended('web-push:scheduler', 0)) then return; end if;
  delete from public.web_push_jobs
   where status in ('sent', 'failed', 'canceled') and created_at < now() - interval '7 days';

  for due_subscription in
    select * from public.web_push_subscriptions where rewards_enabled and next_reward_at <= now()
    for update skip locked
  loop
    if not exists(select 1 from public.daily_checkins where user_id = due_subscription.user_id and day = today) then
      insert into public.web_push_jobs(subscription_id, kind, dedupe_key, context, expires_at)
      values(due_subscription.id, 'reward', 'reward:' || today::text, jsonb_build_object('day', today), now() + interval '1 hour')
      on conflict(subscription_id, dedupe_key) do nothing;
    end if;
    update public.web_push_subscriptions
       set next_reward_at = public._next_web_reward(due_subscription.timezone, due_subscription.reward_time)
     where id = due_subscription.id;
  end loop;

  -- Continue watching with 1d / 3d / 7d stages; title stripped for 18+ dramas.
  insert into public.web_push_jobs(subscription_id, kind, dedupe_key, context)
  select
    s.id,
    'continue',
    'continue:' || h.drama_id::text || ':' || extract(epoch from h.updated_at)::bigint::text || ':' || st.stage::text || 'd',
    jsonb_build_object(
      'drama_id', h.drama_id,
      'episode_number', h.episode_number,
      'watched_at', h.updated_at,
      'stage', st.stage,
      'is_adult', (coalesce(d.age_rating, 16) >= 18),
      'title', case when coalesce(d.age_rating, 16) >= 18 then null else d.title end
    )
  from public.web_push_subscriptions s
  join lateral (
    select * from public.watch_history w where w.user_id = s.user_id order by w.updated_at desc limit 1
  ) h on true
  join public.dramas d on d.id = h.drama_id and d.is_published
  join public.episodes e on e.drama_id = d.id and e.episode_number = h.episode_number
  cross join lateral (
    select case
      when h.updated_at <= now() - interval '7 days' and h.updated_at > now() - interval '10 days' then 7
      when h.updated_at <= now() - interval '3 days' and h.updated_at > now() - interval '7 days' then 3
      when h.updated_at <= now() - interval '24 hours' and h.updated_at > now() - interval '3 days' then 1
      else null
    end as stage
  ) st
  where s.continue_enabled
    and st.stage is not null
    and (now() at time zone s.timezone)::time between time '10:00' and time '20:59:59'
    and (
      h.episode_number < (select max(episode_number) from public.episodes where drama_id = d.id)
      or e.duration_seconds is null
      or h.position_seconds < greatest(e.duration_seconds - 2, 1)
    )
  on conflict(subscription_id, dedupe_key) do nothing;

  -- Browser movie recommendations every 2 days (non-18+ dramas only for safe browser lock screens).
  for due_subscription in
    select * from public.web_push_subscriptions s
     where s.recommendations_enabled
       and (s.last_recommendation_at is null or s.last_recommendation_at <= now() - interval '2 days')
       and (now() at time zone s.timezone)::time between time '10:00' and time '20:59:59'
       and not exists (
         select 1 from public.web_push_jobs recent
          where recent.subscription_id = s.id
            and recent.kind in ('continue', 'recommendation', 'campaign')
            and recent.created_at > now() - interval '12 hours'
       )
     for update skip locked
  loop
    select d.id, d.title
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
            and prev.created_at > now() - interval '30 days'
       )
     order by (d.created_at > now() - interval '14 days') desc, d.play_count desc, d.created_at desc
     limit 1;

    if found then
      insert into public.web_push_jobs(subscription_id, kind, dedupe_key, context)
      values(
        due_subscription.id,
        'recommendation',
        'reco:' || pick.id::text || ':' || to_char(today, 'YYYY-MM-DD'),
        jsonb_build_object('drama_id', pick.id, 'is_adult', false, 'title', pick.title)
      )
      on conflict(subscription_id, dedupe_key) do nothing;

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
         or exists(select 1 from public.daily_checkins where user_id = s.user_id and day = public._today())
       ))
       or (j.kind = 'continue' and (
         not s.continue_enabled
         or not exists(
           select 1 from public.watch_history h join public.dramas d on d.id = h.drama_id and d.is_published
            where h.user_id = s.user_id
              and h.drama_id = (j.context->>'drama_id')::uuid
              and h.updated_at = (j.context->>'watched_at')::timestamptz
              and not exists(select 1 from public.watch_history newer where newer.user_id = s.user_id and newer.updated_at > h.updated_at)
         )
       ))
       or (j.kind = 'recommendation' and (
         not s.recommendations_enabled
         or not exists(select 1 from public.dramas d where d.id = (j.context->>'drama_id')::uuid and d.is_published)
       ))
       or (j.kind = 'campaign' and (
         not s.recommendations_enabled
         or exists(select 1 from public.push_campaigns c where c.id = j.campaign_id and c.status = 'canceled')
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
    select j.id from public.web_push_jobs j join public.web_push_subscriptions s on s.id = j.subscription_id
     where j.status = 'pending' and j.available_at <= now() and j.attempts < 5
       and (j.kind not in ('continue', 'recommendation')
            or (now() at time zone s.timezone)::time between time '10:00' and time '20:59:59')
     order by (j.kind in ('test', 'campaign')) desc, j.created_at
     limit least(greatest(p_limit, 1), 10) for update of j skip locked
  ), claimed as (
    update public.web_push_jobs j
       set status = 'sending', attempts = attempts + 1, locked_at = now(), claim_token = gen_random_uuid()
      from candidates c where j.id = c.id returning j.*
  )
  select coalesce(json_agg(json_build_object(
    'id', j.id, 'claim_token', j.claim_token, 'campaign_id', j.campaign_id,
    'kind', j.kind, 'context', j.context, 'expires_at', j.expires_at,
    'user_id', s.user_id, 'endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth_key
  )), '[]'::json) into result
  from claimed j join public.web_push_subscriptions s on s.id = j.subscription_id;
  return result;
end;
$$;

create or replace function public.finish_web_push_job(
  p_id uuid, p_claim_token uuid, p_success boolean, p_http_status integer default 0
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  job public.web_push_jobs;
  terminal boolean;
begin
  select * into job from public.web_push_jobs
   where id = p_id and status = 'sending' and claim_token = p_claim_token for update;
  if not found then return; end if;
  if p_http_status in (404, 410) then
    delete from public.web_push_subscriptions where id = job.subscription_id;
    perform public._refresh_campaign_status(job.campaign_id);
    return;
  end if;
  terminal := p_success or job.attempts >= 5 or (p_http_status between 400 and 499 and p_http_status <> 429);
  update public.web_push_jobs
     set status = case when p_success then 'sent' when terminal then 'failed' else 'pending' end,
         sent_at = case when p_success then now() else null end,
         available_at = now() + make_interval(secs => least(3600, 60 * power(2, least(job.attempts - 1, 6)))::integer),
         claim_token = null, locked_at = null,
         last_error_code = case when p_success then null else p_http_status end
   where id = p_id;
  if terminal then
    perform public._refresh_campaign_status(job.campaign_id);
  end if;
end;
$$;

-- ---------------------------------------------------------------- admin push RPCs (require MFA aal2 via is_admin())

create or replace function public.admin_push_stats() returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  return json_build_object(
    'ios', (select count(*)::int from public.mobile_push_tokens where platform = 'ios'),
    'ios_reco', (select count(*)::int from public.mobile_push_tokens where platform = 'ios' and recommendations_enabled),
    'android', (select count(*)::int from public.mobile_push_tokens where platform = 'android'),
    'android_reco', (select count(*)::int from public.mobile_push_tokens where platform = 'android' and recommendations_enabled),
    'web', (select count(*)::int from public.web_push_subscriptions),
    'web_reco', (select count(*)::int from public.web_push_subscriptions where recommendations_enabled)
  );
end;
$$;

create or replace function public.admin_list_push_campaigns(p_limit integer default 30) returns json
language plpgsql stable security definer set search_path = '' as $$
declare
  lim integer := least(greatest(coalesce(p_limit, 30), 1), 100);
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  return coalesce(
    (select json_agg(t order by t.created_at desc)
     from (
       select
         c.id,
         c.title,
         c.body,
         c.drama_id,
         d.title as drama_title,
         c.is_adult,
         c.audience,
         c.status,
         c.target_count,
         c.created_at,
         c.canceled_at,
         (
           (select count(*) from public.mobile_push_jobs mj where mj.campaign_id = c.id and mj.status = 'sent')
           + (select count(*) from public.web_push_jobs wj where wj.campaign_id = c.id and wj.status = 'sent')
         )::int as sent_count,
         (
           (select count(*) from public.mobile_push_jobs mj where mj.campaign_id = c.id and mj.status in ('pending', 'sending'))
           + (select count(*) from public.web_push_jobs wj where wj.campaign_id = c.id and wj.status in ('pending', 'sending'))
         )::int as pending_count,
         (
           (select count(*) from public.mobile_push_jobs mj where mj.campaign_id = c.id and mj.status = 'failed')
           + (select count(*) from public.web_push_jobs wj where wj.campaign_id = c.id and wj.status = 'failed')
         )::int as failed_count
       from public.push_campaigns c
       left join public.dramas d on d.id = c.drama_id
       order by c.created_at desc
       limit lim
     ) t),
    '[]'::json
  );
end;
$$;

create or replace function public.admin_create_push_campaign(
  p_title    text,
  p_body     text,
  p_drama_id uuid default null,
  p_audience text default 'all'
) returns json
language plpgsql security definer set search_path = '' as $$
declare
  clean_title text := btrim(coalesce(p_title, ''));
  clean_body  text := btrim(coalesce(p_body, ''));
  aud         text := coalesce(p_audience, 'all');
  adult       boolean := false;
  camp        public.push_campaigns;
  mob_count   integer := 0;
  web_count   integer := 0;
  payload_ctx jsonb;
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if char_length(clean_title) = 0 then raise exception 'TITLE_REQUIRED' using errcode = '22023'; end if;
  if char_length(clean_title) > 120 then raise exception 'TITLE_TOO_LONG' using errcode = '22023'; end if;
  if char_length(clean_body) = 0 then raise exception 'BODY_REQUIRED' using errcode = '22023'; end if;
  if char_length(clean_body) > 300 then raise exception 'BODY_TOO_LONG' using errcode = '22023'; end if;
  if aud not in ('all', 'ios', 'android', 'web') then
    raise exception 'BAD_AUDIENCE' using errcode = '22023';
  end if;

  if p_drama_id is not null then
    select (coalesce(d.age_rating, 16) >= 18) into adult
      from public.dramas d
     where d.id = p_drama_id and d.is_published;
    if not found then
      raise exception 'DRAMA_NOT_FOUND' using errcode = '22023';
    end if;
    if adult and aud = 'ios' then
      raise exception 'ADULT_NOT_ALLOWED_IOS' using errcode = '22023';
    end if;
  end if;

  insert into public.push_campaigns (title, body, drama_id, is_adult, audience, created_by)
  values (clean_title, clean_body, p_drama_id, adult, aud, auth.uid())
  returning * into camp;

  -- Mask 18+ copy inside the queued payload so adult titles never leak to lock screens.
  payload_ctx := jsonb_build_object(
    'campaign_id', camp.id,
    'drama_id', p_drama_id,
    'is_adult', adult,
    'title', case when adult then null else clean_title end,
    'body', case when adult then null else clean_body end
  );

  if aud in ('all', 'ios', 'android') then
    insert into public.mobile_push_jobs (token_id, campaign_id, kind, dedupe_key, context, expires_at)
    select t.id, camp.id, 'campaign', 'campaign:' || camp.id::text, payload_ctx, now() + interval '2 days'
      from public.mobile_push_tokens t
     where t.recommendations_enabled
       and (aud = 'all' or t.platform = aud)
       and (not adult or (t.platform <> 'ios' and t.include_adult))
    on conflict (token_id, dedupe_key) do nothing;
    get diagnostics mob_count = row_count;
  end if;

  if aud in ('all', 'web') and not adult then
    insert into public.web_push_jobs (subscription_id, campaign_id, kind, dedupe_key, context, expires_at)
    select s.id, camp.id, 'campaign', 'campaign:' || camp.id::text, payload_ctx, now() + interval '2 days'
      from public.web_push_subscriptions s
     where s.recommendations_enabled
    on conflict (subscription_id, dedupe_key) do nothing;
    get diagnostics web_count = row_count;
  end if;

  update public.push_campaigns
     set target_count = mob_count + web_count,
         status = case when (mob_count + web_count) = 0 then 'sent' else 'queued' end
   where id = camp.id
   returning * into camp;

  return json_build_object(
    'id', camp.id,
    'status', camp.status,
    'target_count', camp.target_count,
    'mobile_targets', mob_count,
    'web_targets', web_count,
    'is_adult', camp.is_adult
  );
end;
$$;

create or replace function public.admin_cancel_push_campaign(p_id uuid) returns json
language plpgsql security definer set search_path = '' as $$
declare
  camp public.push_campaigns;
  mob_canceled integer := 0;
  web_canceled integer := 0;
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  select * into camp from public.push_campaigns where id = p_id for update;
  if not found then raise exception 'CAMPAIGN_NOT_FOUND' using errcode = '22023'; end if;

  update public.mobile_push_jobs
     set status = 'canceled', claim_token = null
   where campaign_id = p_id and status = 'pending';
  get diagnostics mob_canceled = row_count;

  update public.web_push_jobs
     set status = 'canceled', claim_token = null
   where campaign_id = p_id and status = 'pending';
  get diagnostics web_canceled = row_count;

  update public.push_campaigns
     set status = 'canceled', canceled_at = coalesce(canceled_at, now())
   where id = p_id
   returning * into camp;

  return json_build_object(
    'id', camp.id,
    'status', camp.status,
    'canceled_jobs', mob_canceled + web_canceled
  );
end;
$$;

revoke all on function public.admin_push_stats() from public, anon;
revoke all on function public.admin_list_push_campaigns(integer) from public, anon;
revoke all on function public.admin_create_push_campaign(text, text, uuid, text) from public, anon;
revoke all on function public.admin_cancel_push_campaign(uuid) from public, anon;
grant execute on function public.admin_push_stats() to authenticated;
grant execute on function public.admin_list_push_campaigns(integer) to authenticated;
grant execute on function public.admin_create_push_campaign(text, text, uuid, text) to authenticated;
grant execute on function public.admin_cancel_push_campaign(uuid) to authenticated;
