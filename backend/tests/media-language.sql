-- Account media language preferences (independent audio + subtitle languages; subtitles always on).
-- Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/media-language.sql
create or replace function pg_temp.assert_true(ok boolean, label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %', label; end if;
end $$;

do $$
declare
  u1 uuid := gen_random_uuid();
  u2 uuid := gen_random_uuid();
  guest uuid := gen_random_uuid();
  res json;
  stored_subs boolean;
  bad_lang_rejected boolean := false;
  bad_sub_rejected boolean := false;
begin
  insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  values
    (u1, 'lang1@example.invalid', now(), false),
    (u2, 'lang2@example.invalid', now(), false);
  insert into auth.users(id, is_anonymous) values (guest, true);

  perform set_config('request.jwt.claim.role', 'authenticated', true);

  -- Registered user defaults to lang='ru', subtitle_lang='ru', subtitles_on=true
  perform set_config('request.jwt.claim.sub', u1::text, true);
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'ru', 'default lang is ru');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'ru', 'default subtitle_lang is ru');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'default subtitles_on is true');
  perform pg_temp.assert_true((res->>'registered')::boolean = true, 'u1 is registered');

  -- Switching audio language to 'en' persists and leaves subtitle_lang unchanged
  res := public.set_my_media_language(p_lang => 'EN');
  perform pg_temp.assert_true(res->>'lang' = 'en', 'normalized lang is en');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'ru', 'subtitle_lang unchanged after audio switch');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'subtitles_on is true');
  perform pg_temp.assert_true((res->>'saved')::boolean = true, 'u1 saved');
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'en', 'get_my_media_language returns en');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'ru', 'get_my_media_language keeps subtitle_lang ru');

  -- Switching subtitle language to 'zh' persists and leaves audio lang unchanged
  res := public.set_my_media_language(p_subtitle_lang => 'ZH');
  perform pg_temp.assert_true(res->>'lang' = 'en', 'audio lang stays en');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'zh', 'normalized subtitle_lang is zh');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'subtitles_on stays true');
  perform pg_temp.assert_true((res->>'saved')::boolean = true, 'subtitle_lang saved');
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'en', 'get_my_media_language keeps en');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'zh', 'get_my_media_language returns zh');

  -- Attempting to turn subtitles off (legacy p_subtitles_on => false) is ignored
  res := public.set_my_media_language(p_subtitles_on => false);
  perform pg_temp.assert_true(res->>'lang' = 'en', 'lang stays en on legacy subtitles_on=false');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'zh', 'subtitle_lang stays zh on legacy subtitles_on=false');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'subtitles_on remains true in response');
  select p.subtitles_on into stored_subs from public.profiles p where p.id = u1;
  perform pg_temp.assert_true(stored_subs = true, 'profiles.subtitles_on remains true in table');

  -- Another account keeps its own defaults ('ru', 'ru', true)
  perform set_config('request.jwt.claim.sub', u2::text, true);
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'ru', 'u2 still defaults to ru');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'ru', 'u2 subtitle_lang still defaults to ru');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'u2 subtitles_on is true');

  -- Guest user gets defaults and does not persist to DB
  perform set_config('request.jwt.claim.sub', guest::text, true);
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'ru', 'guest defaults to ru');
  perform pg_temp.assert_true(res->>'subtitle_lang' = 'ru', 'guest subtitle_lang defaults to ru');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'guest subtitles_on is true');
  perform pg_temp.assert_true((res->>'registered')::boolean = false, 'guest not registered');
  res := public.set_my_media_language(p_lang => 'en', p_subtitle_lang => 'zh', p_subtitles_on => false);
  perform pg_temp.assert_true((res->>'saved')::boolean = false, 'guest not saved to DB');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'guest subtitles_on stays true');

  -- Invalid audio language code is rejected
  perform set_config('request.jwt.claim.sub', u1::text, true);
  begin
    perform public.set_my_media_language(p_lang => 'bad lang!');
  exception when others then
    bad_lang_rejected := sqlerrm like '%INVALID_MEDIA_LANG%';
  end;
  perform pg_temp.assert_true(bad_lang_rejected, 'invalid p_lang rejected');

  -- Invalid subtitle language code is rejected
  begin
    perform public.set_my_media_language(p_subtitle_lang => 'bad sub!');
  exception when others then
    bad_sub_rejected := sqlerrm like '%INVALID_MEDIA_LANG%';
  end;
  perform pg_temp.assert_true(bad_sub_rejected, 'invalid p_subtitle_lang rejected');
end $$;
