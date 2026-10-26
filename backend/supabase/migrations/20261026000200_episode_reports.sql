-- Private support reports from the episode player. No public posts or comments.
create table public.episode_reports (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references auth.users(id) on delete set null,
  episode_id uuid references public.episodes(id) on delete set null,
  drama_id uuid references public.dramas(id) on delete set null,
  drama_title text not null,
  episode_number integer not null,
  kind text not null check (kind in ('playback', 'audio', 'subtitles', 'wrong_episode', 'other')),
  description text not null default '' check (char_length(description) <= 1000),
  position_seconds integer not null default 0 check (position_seconds between 0 and 86400),
  platform text not null check (platform in ('ios', 'android', 'web', 'other')),
  status text not null default 'new' check (status in ('new', 'in_progress', 'resolved')),
  admin_note text not null default '' check (char_length(admin_note) <= 1000),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);

create index episode_reports_status_created_idx on public.episode_reports(status, created_at desc);
create index episode_reports_user_created_idx on public.episode_reports(user_id, created_at desc);
alter table public.episode_reports enable row level security;
revoke all on table public.episode_reports from public, anon, authenticated;
grant all on table public.episode_reports to service_role;

create function public.submit_episode_report(
  p_episode_id uuid,
  p_kind text,
  p_description text default '',
  p_position_seconds integer default 0,
  p_platform text default 'other'
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_user uuid := public._require_user();
  v_description text := btrim(coalesce(p_description, ''));
  v_episode record;
  v_id uuid;
begin
  if p_kind is null or p_kind not in ('playback', 'audio', 'subtitles', 'wrong_episode', 'other') then
    raise exception 'BAD_REPORT_KIND';
  end if;
  if char_length(v_description) > 1000 or (p_kind = 'other' and v_description = '') then
    raise exception 'BAD_REPORT_DESCRIPTION';
  end if;
  if p_position_seconds is null or p_position_seconds < 0 or p_position_seconds > 86400 then
    raise exception 'BAD_REPORT_POSITION';
  end if;
  if p_platform is null or p_platform not in ('ios', 'android', 'web', 'other') then
    raise exception 'BAD_REPORT_PLATFORM';
  end if;
  select e.id, e.drama_id, e.episode_number, d.title
    into v_episode from public.episodes e join public.dramas d on d.id = e.drama_id
    where e.id = p_episode_id and d.is_published;
  if not found then raise exception 'EPISODE_NOT_FOUND'; end if;

  -- Serialize per account; retrying a timed-out submission does not create duplicates.
  perform pg_advisory_xact_lock(hashtextextended('episode_reports:' || v_user::text, 0));
  select id into v_id from public.episode_reports
    where user_id = v_user and episode_id = p_episode_id and kind = p_kind
      and description = v_description and created_at > now() - interval '5 minutes'
    order by created_at desc limit 1;
  if found then return v_id; end if;
  if (select count(*) from public.episode_reports
      where user_id = v_user and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'TOO_MANY_REPORTS';
  end if;

  insert into public.episode_reports(user_id, episode_id, drama_id, drama_title,
    episode_number, kind, description, position_seconds, platform)
  values(v_user, v_episode.id, v_episode.drama_id, v_episode.title,
    v_episode.episode_number, p_kind, v_description, p_position_seconds, p_platform)
  returning id into v_id;
  return v_id;
end;
$$;

create function public.admin_list_episode_reports(
  p_status text default 'new', p_offset integer default 0, p_limit integer default 50
) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_items jsonb;
  v_total bigint;
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_status is null or p_status not in ('all', 'new', 'in_progress', 'resolved') then
    raise exception 'BAD_REPORT_STATUS';
  end if;
  if p_offset is null or p_offset < 0 or p_limit is null or p_limit < 1 or p_limit > 100 then
    raise exception 'BAD_REPORT_PAGE';
  end if;
  select count(*) into v_total from public.episode_reports
    where p_status = 'all' or status = p_status;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.created_at desc, t.id desc), '[]'::jsonb)
    into v_items from (
      select r.id, r.user_id, u.email as reporter_email, r.episode_id, r.drama_id,
        r.drama_title, r.episode_number, r.kind, r.description, r.position_seconds,
        r.platform, r.status, r.admin_note, r.created_at, r.updated_at
      from public.episode_reports r left join auth.users u on u.id = r.user_id
      where p_status = 'all' or r.status = p_status
      order by r.created_at desc, r.id desc limit p_limit offset p_offset
    ) t;
  return jsonb_build_object('items', v_items, 'total', v_total);
end;
$$;

create function public.admin_update_episode_report(
  p_report_id uuid, p_status text, p_admin_note text default ''
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_status is null or p_status not in ('new', 'in_progress', 'resolved') then
    raise exception 'BAD_REPORT_STATUS';
  end if;
  if char_length(coalesce(p_admin_note, '')) > 1000 then raise exception 'BAD_REPORT_NOTE'; end if;
  update public.episode_reports set status = p_status, admin_note = btrim(coalesce(p_admin_note, '')),
    updated_at = now(), updated_by = auth.uid()
    where id = p_report_id;
  if not found then raise exception 'REPORT_NOT_FOUND'; end if;
end;
$$;

revoke execute on function public.submit_episode_report(uuid, text, text, integer, text) from public, anon;
grant execute on function public.submit_episode_report(uuid, text, text, integer, text) to authenticated;
revoke execute on function public.admin_list_episode_reports(text, integer, integer) from public, anon;
grant execute on function public.admin_list_episode_reports(text, integer, integer) to authenticated;
revoke execute on function public.admin_update_episode_report(uuid, text, text) from public, anon;
grant execute on function public.admin_update_episode_report(uuid, text, text) to authenticated;

notify pgrst, 'reload schema';
