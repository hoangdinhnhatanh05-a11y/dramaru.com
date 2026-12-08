-- Account media language preferences (audio + subtitles).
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
  bad_rejected boolean := false;
begin
  insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  values
    (u1, 'lang1@example.invalid', now(), false),
    (u2, 'lang2@example.invalid', now(), false);
  insert into auth.users(id, is_anonymous) values (guest, true);

  perform set_config('request.jwt.claim.role', 'authenticated', true);

  -- Registered user defaults to 'ru' and subtitles_on = true
  perform set_config('request.jwt.claim.sub', u1::text, true);
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'ru', 'default lang is ru');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'default subtitles_on is true');
  perform pg_temp.assert_true((res->>'registered')::boolean = true, 'u1 is registered');

  -- Switching language to 'en' persists for u1
  res := public.set_my_media_language('EN', null);
  perform pg_temp.assert_true(res->>'lang' = 'en', 'normalized lang is en');
  perform pg_temp.assert_true((res->>'saved')::boolean = true, 'u1 saved');
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'en', 'get_my_media_language returns en');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'subtitles_on stays true');

  -- Toggling subtitles off keeps lang = 'en'
  res := public.set_my_media_language(null, false);
  perform pg_temp.assert_true(res->>'lang' = 'en', 'lang stays en');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = false, 'subtitles_on updated to false');

  -- Another account keeps its own default ('ru', true)
  perform set_config('request.jwt.claim.sub', u2::text, true);
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'ru', 'u2 still defaults to ru');
  perform pg_temp.assert_true((res->>'subtitles_on')::boolean = true, 'u2 subtitles_on is true');

  -- Guest user gets defaults and does not persist to DB
  perform set_config('request.jwt.claim.sub', guest::text, true);
  res := public.get_my_media_language();
  perform pg_temp.assert_true(res->>'lang' = 'ru', 'guest defaults to ru');
  perform pg_temp.assert_true((res->>'registered')::boolean = false, 'guest not registered');
  res := public.set_my_media_language('en', false);
  perform pg_temp.assert_true((res->>'saved')::boolean = false, 'guest not saved to DB');

  -- Invalid language code is rejected
  perform set_config('request.jwt.claim.sub', u1::text, true);
  begin
    perform public.set_my_media_language('bad lang!', null);
  exception when others then
    bad_rejected := sqlerrm like '%INVALID_MEDIA_LANG%';
  end;
  perform pg_temp.assert_true(bad_rejected, 'invalid lang rejected');
end $$;
