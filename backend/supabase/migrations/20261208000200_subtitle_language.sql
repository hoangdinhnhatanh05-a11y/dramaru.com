-- Lưu ngôn ngữ phụ đề riêng biệt với ngôn ngữ lồng tiếng theo từng tài khoản.
-- Phụ đề luôn bật (không cho phép tắt); cột subtitles_on và tham số p_subtitles_on
-- được giữ lại để tương thích với client cũ nhưng luôn giữ giá trị true.

alter table public.profiles
  add column if not exists subtitle_lang text not null default 'ru';

update public.profiles
set subtitle_lang = media_lang
where subtitle_lang = 'ru'
  and media_lang not in ('ru', 'original');

update public.profiles
set subtitles_on = true
where subtitles_on is false;

comment on column public.profiles.subtitles_on is
  'Deprecated: subtitles are always on; kept for older clients.';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'profiles_subtitle_lang_check'
      and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_subtitle_lang_check
      check (subtitle_lang ~ '^[a-z0-9_-]{1,24}$');
  end if;
end $$;

create or replace function public.get_my_media_language() returns json
language sql stable security definer set search_path = '' as $$
  select case
    when public._is_registered_user(auth.uid()) then coalesce(
      (select json_build_object(
        'lang', p.media_lang,
        'subtitle_lang', p.subtitle_lang,
        'subtitles_on', true,
        'registered', true
      )
      from public.profiles p
      where p.id = auth.uid()),
      json_build_object(
        'lang', 'ru',
        'subtitle_lang', 'ru',
        'subtitles_on', true,
        'registered', true
      )
    )
    else json_build_object(
      'lang', 'ru',
      'subtitle_lang', 'ru',
      'subtitles_on', true,
      'registered', false
    )
  end
$$;

drop function if exists public.set_my_media_language(text, boolean);

create function public.set_my_media_language(
  p_lang text default null,
  p_subtitle_lang text default null,
  p_subtitles_on boolean default null
) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_lang text := nullif(lower(trim(p_lang)), '');
  v_sub text := nullif(lower(trim(p_subtitle_lang)), '');
  v_row public.profiles;
begin
  if v_lang is not null and v_lang !~ '^[a-z0-9_-]{1,24}$' then
    raise exception 'INVALID_MEDIA_LANG';
  end if;
  if v_sub is not null and v_sub !~ '^[a-z0-9_-]{1,24}$' then
    raise exception 'INVALID_MEDIA_LANG';
  end if;

  if not public._is_registered_user(v_uid) then
    return json_build_object(
      'lang', coalesce(v_lang, 'ru'),
      'subtitle_lang', coalesce(v_sub, 'ru'),
      'subtitles_on', true,
      'saved', false
    );
  end if;

  update public.profiles
  set
    media_lang = coalesce(v_lang, media_lang),
    subtitle_lang = coalesce(v_sub, subtitle_lang),
    subtitles_on = true
  where id = v_uid
  returning * into v_row;

  if not found then
    return json_build_object(
      'lang', coalesce(v_lang, 'ru'),
      'subtitle_lang', coalesce(v_sub, 'ru'),
      'subtitles_on', true,
      'saved', false
    );
  end if;

  return json_build_object(
    'lang', v_row.media_lang,
    'subtitle_lang', v_row.subtitle_lang,
    'subtitles_on', true,
    'saved', true
  );
end $$;

revoke all on function public.get_my_media_language() from public, anon;
grant execute on function public.get_my_media_language() to authenticated;

revoke all on function public.set_my_media_language(text, text, boolean) from public, anon;
grant execute on function public.set_my_media_language(text, text, boolean) to authenticated;
