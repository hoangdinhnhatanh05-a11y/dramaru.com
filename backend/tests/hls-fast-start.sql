-- HLS fast-start: master.m3u8 p_lang DEFAULT selection, _video_meta shared signature,
-- and single-episode refresh_episode_play_url().
-- Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/hls-fast-start.sql
create or replace function pg_temp.assert_true(ok boolean, label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %', label; end if;
end $$;

do $$
declare
  u1 uuid := gen_random_uuid();
  d_id uuid := gen_random_uuid();
  ep1_id uuid := gen_random_uuid();
  ep2_id uuid := gen_random_uuid();
  d_row public.dramas;
  ep1_row public.episodes;
  v_exp bigint;
  v_sig text;
  m3u8_default text;
  m3u8_en text;
  m3u8_unknown text;
  meta json;
  play_url text;
  play_qs text;
  sub0_url text;
  sub1_url text;
  refreshed json;
begin
  -- Configure deterministic HLS/CDN settings inside the rolled-back transaction
  update public.app_settings set value = '"https://api.example.ru/functions/v1/hls"'::jsonb where key = 'hls_base_url';
  update public.app_settings set value = '"https://video.example.ru"'::jsonb where key = 'cdn_base_url';
  update public.app_settings set value = '"TestSecretKey12345"'::jsonb where key = 'cdn_secure_token';
  update public.app_settings set value = '21600'::jsonb where key = 'cdn_link_ttl_seconds';

  insert into auth.users(id, email, email_confirmed_at, is_anonymous)
  values (u1, 'hls-fast-start@example.invalid', now(), false);

  insert into public.dramas (id, title, is_published, free_episodes, episode_price)
  values (d_id, 'Тест Быстрого Старта', true, 1, 10)
  returning * into d_row;

  insert into public.episodes (id, drama_id, episode_number, video_path, duration_seconds)
  values
    (ep1_id, d_id, 1, 'videos/test/001/video.mp4', 60),
    (ep2_id, d_id, 2, 'videos/test/002/video.mp4', 60);

  select * into ep1_row from public.episodes where id = ep1_id;

  insert into public.episode_media (episode_id, base_path, video, tracks, source_fingerprint)
  values
    (ep1_id, 'videos/test/001/abc',
      jsonb_build_object(
        'file', 'video.mp4',
        'playlist', E'#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-MAP:URI="{{URI}}",BYTERANGE="100@0"\n#EXTINF:2.000,\n#EXT-X-BYTERANGE:1000@100\n{{URI}}\n#EXT-X-ENDLIST\n',
        'bandwidth', 2000000,
        'codecs', 'avc1.64001f',
        'resolution', '720x1280',
        'frame_rate', 25
      ),
      jsonb_build_array(
        jsonb_build_object(
          'lang', 'ru', 'hls_lang', 'ru', 'name', 'Русский', 'default', true,
          'file', 'audio-ru.mp4',
          'playlist', E'#EXTM3U\n#EXT-X-VERSION:7\n#EXTINF:2.000,\n#EXT-X-BYTERANGE:200@0\n{{URI}}\n#EXT-X-ENDLIST\n',
          'codecs', 'mp4a.40.2', 'bandwidth', 128000, 'channels', '2',
          'subtitle', E'WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nПривет\n'
        ),
        jsonb_build_object(
          'lang', 'en', 'hls_lang', 'en', 'name', 'English', 'default', false,
          'file', 'audio-en.mp4',
          'playlist', E'#EXTM3U\n#EXT-X-VERSION:7\n#EXTINF:2.000,\n#EXT-X-BYTERANGE:200@0\n{{URI}}\n#EXT-X-ENDLIST\n',
          'codecs', 'mp4a.40.2', 'bandwidth', 128000, 'channels', '2',
          'subtitle', E'WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nHello\n'
        )
      ),
      'fp-ep1'),
    (ep2_id, 'videos/test/002/abc',
      jsonb_build_object(
        'file', 'video.mp4',
        'playlist', E'#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-MAP:URI="{{URI}}",BYTERANGE="100@0"\n#EXTINF:2.000,\n#EXT-X-BYTERANGE:1000@100\n{{URI}}\n#EXT-X-ENDLIST\n',
        'bandwidth', 2000000,
        'codecs', 'avc1.64001f',
        'resolution', '720x1280',
        'frame_rate', 25
      ),
      jsonb_build_array(
        jsonb_build_object(
          'lang', 'ru', 'hls_lang', 'ru', 'name', 'Русский', 'default', true,
          'file', 'audio-ru.mp4',
          'playlist', E'#EXTM3U\n#EXT-X-VERSION:7\n#EXTINF:2.000,\n#EXT-X-BYTERANGE:200@0\n{{URI}}\n#EXT-X-ENDLIST\n',
          'codecs', 'mp4a.40.2', 'bandwidth', 128000, 'channels', '2',
          'subtitle', E'WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nВторая серия\n'
        )
      ),
      'fp-ep2');

  v_exp := (extract(epoch from now())::bigint + 3600);
  v_sig := public._hls_sig(ep1_id, v_exp);
  perform pg_temp.assert_true(v_sig is not null, '_hls_sig produced non-null signature');

  -- 1. hls_playlist with p_lang => null sets ru DEFAULT=YES and en DEFAULT=NO
  m3u8_default := public.hls_playlist(ep1_id, 'master.m3u8', v_exp, v_sig, null);
  perform pg_temp.assert_true(
    m3u8_default like '%LANGUAGE="ru",NAME="Русский",DEFAULT=YES%',
    'p_lang=null sets ru DEFAULT=YES'
  );
  perform pg_temp.assert_true(
    m3u8_default like '%LANGUAGE="en",NAME="English",DEFAULT=NO%',
    'p_lang=null sets en DEFAULT=NO'
  );

  -- 2. hls_playlist with p_lang => 'EN' sets en DEFAULT=YES and ru DEFAULT=NO
  m3u8_en := public.hls_playlist(ep1_id, 'master.m3u8', v_exp, v_sig, 'EN');
  perform pg_temp.assert_true(
    m3u8_en like '%LANGUAGE="en",NAME="English",DEFAULT=YES%',
    'p_lang=EN sets en DEFAULT=YES'
  );
  perform pg_temp.assert_true(
    m3u8_en like '%LANGUAGE="ru",NAME="Русский",DEFAULT=NO%',
    'p_lang=EN sets ru DEFAULT=NO'
  );

  -- 3. hls_playlist with unknown p_lang => 'fr' falls back to ru DEFAULT=YES
  m3u8_unknown := public.hls_playlist(ep1_id, 'master.m3u8', v_exp, v_sig, 'fr');
  perform pg_temp.assert_true(
    m3u8_unknown like '%LANGUAGE="ru",NAME="Русский",DEFAULT=YES%',
    'unknown p_lang=fr falls back to ru DEFAULT=YES'
  );
  perform pg_temp.assert_true(
    m3u8_unknown like '%LANGUAGE="en",NAME="English",DEFAULT=NO%',
    'unknown p_lang=fr leaves en DEFAULT=NO'
  );

  -- 4. _video_meta produces valid play_url and subtitles[].url sharing exact same exp and sig
  meta := public._video_meta(ep1_row, d_row, true);
  play_url := meta->>'play_url';
  sub0_url := meta->'subtitles'->0->>'url';
  sub1_url := meta->'subtitles'->1->>'url';

  perform pg_temp.assert_true(
    play_url like 'https://api.example.ru/functions/v1/hls/' || ep1_id || '/master.m3u8?exp=%&sig=%',
    '_video_meta play_url has expected HLS URL format'
  );
  play_qs := substring(play_url from '\?exp=.*$');
  perform pg_temp.assert_true(
    sub0_url = 'https://api.example.ru/functions/v1/hls/' || ep1_id || '/sub-ru.vtt' || play_qs,
    'sub-ru.vtt shares exact same exp and sig as play_url'
  );
  perform pg_temp.assert_true(
    sub1_url = 'https://api.example.ru/functions/v1/hls/' || ep1_id || '/sub-en.vtt' || play_qs,
    'sub-en.vtt shares exact same exp and sig as play_url'
  );

  -- 5. refresh_episode_play_url: unlocked (free/unlocked) vs locked episode
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', u1::text, true);

  -- Free episode 1 -> unlocked play_url, vip = false
  refreshed := public.refresh_episode_play_url(d_id, ep1_id);
  perform pg_temp.assert_true(refreshed is not null, 'refresh_episode_play_url returns ep1');
  perform pg_temp.assert_true((refreshed->>'vip')::boolean = false, 'free ep1 has vip=false');
  perform pg_temp.assert_true(
    (refreshed->>'play_url') like 'https://api.example.ru/functions/v1/hls/' || ep1_id || '/master.m3u8?exp=%&sig=%',
    'free ep1 has unlocked play_url'
  );

  -- Locked episode 2 -> play_url is null, vip = true
  refreshed := public.refresh_episode_play_url(d_id, ep2_id);
  perform pg_temp.assert_true(refreshed is not null, 'refresh_episode_play_url returns ep2');
  perform pg_temp.assert_true((refreshed->>'vip')::boolean = true, 'locked ep2 has vip=true');
  perform pg_temp.assert_true(refreshed->>'play_url' is null, 'locked ep2 has null play_url');

  -- Unlock episode 2 for u1 -> unlocked play_url, vip = false
  insert into public.unlocks(user_id, episode_id) values (u1, ep2_id);
  refreshed := public.refresh_episode_play_url(d_id, ep2_id);
  perform pg_temp.assert_true((refreshed->>'vip')::boolean = false, 'unlocked ep2 has vip=false');
  perform pg_temp.assert_true(
    (refreshed->>'play_url') like 'https://api.example.ru/functions/v1/hls/' || ep2_id || '/master.m3u8?exp=%&sig=%',
    'unlocked ep2 has play_url'
  );
end $$;
