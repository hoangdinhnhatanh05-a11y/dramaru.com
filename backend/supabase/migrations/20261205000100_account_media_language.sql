-- Lưu cài đặt ngôn ngữ phát video (âm thanh + phụ đề) theo từng tài khoản.
-- Mặc định mỗi tài khoản là tiếng Nga ('ru') và bật sẵn phụ đề (subtitles_on = true).

alter table public.profiles
  add column if not exists media_lang text not null default 'ru',
  add column if not exists subtitles_on boolean not null default true;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'profiles_media_lang_check'
      and conrelid = 'public.profiles'::regclass
  ) then
    alter table public.profiles
      add constraint profiles_media_lang_check
      check (media_lang ~ '^[a-z0-9_-]{1,24}$');
  end if;
end $$;

create or replace function public.get_my_media_language() returns json
language sql stable security definer set search_path = '' as $$
  select case
    when public._is_registered_user(auth.uid()) then coalesce(
      (select json_build_object(
        'lang', p.media_lang,
        'subtitles_on', p.subtitles_on,
        'registered', true
      )
      from public.profiles p
      where p.id = auth.uid()),
      json_build_object('lang', 'ru', 'subtitles_on', true, 'registered', true)
    )
    else json_build_object('lang', 'ru', 'subtitles_on', true, 'registered', false)
  end
$$;

create or replace function public.set_my_media_language(
  p_lang text default null,
  p_subtitles_on boolean default null
) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_lang text := nullif(lower(trim(p_lang)), '');
  v_row public.profiles;
begin
  if v_lang is not null and v_lang !~ '^[a-z0-9_-]{1,24}$' then
    raise exception 'INVALID_MEDIA_LANG';
  end if;

  if not public._is_registered_user(v_uid) then
    return json_build_object(
      'lang', coalesce(v_lang, 'ru'),
      'subtitles_on', coalesce(p_subtitles_on, true),
      'saved', false
    );
  end if;

  update public.profiles
  set
    media_lang = coalesce(v_lang, media_lang),
    subtitles_on = coalesce(p_subtitles_on, subtitles_on)
  where id = v_uid
  returning * into v_row;

  if not found then
    return json_build_object(
      'lang', coalesce(v_lang, 'ru'),
      'subtitles_on', coalesce(p_subtitles_on, true),
      'saved', false
    );
  end if;

  return json_build_object(
    'lang', v_row.media_lang,
    'subtitles_on', v_row.subtitles_on,
    'saved', true
  );
end $$;

revoke all on function public.get_my_media_language() from public, anon;
grant execute on function public.get_my_media_language() to authenticated;

revoke all on function public.set_my_media_language(text, boolean) from public, anon;
grant execute on function public.set_my_media_language(text, boolean) to authenticated;
