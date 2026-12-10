-- Tối ưu khởi động nhanh HLS:
--   1. public.hls_playlist() nhận thêm p_lang để đánh dấu DEFAULT=YES đúng ngôn ngữ người xem
--      ngay trong master.m3u8 (tránh tải track mặc định rồi mới đổi track sau khi init()).
--   2. public._video_meta() tính hls_base_url, expires và _hls_sig() MỘT lần qua CTE materialized
--      thay vì gọi _hls_url() lặp lại cho master.m3u8 và từng file phụ đề.
--   3. public.refresh_episode_play_url() làm mới link phát của một tập duy nhất mà không phải
--      tải lại toàn bộ danh sách tập của bộ phim.

-- ---------------------------------------------------------------- hls_playlist

drop function if exists public.hls_playlist(uuid, text, bigint, text);

create function public.hls_playlist(
  p_episode uuid,
  p_file text,
  p_exp bigint,
  p_sig text,
  p_lang text default null
)
returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_ttl int := coalesce((public._setting('cdn_link_ttl_seconds') #>> '{}')::numeric::int, 21600);
  v_now bigint := extract(epoch from now())::bigint;
  v_pref_lang text := nullif(lower(trim(p_lang)), '');
  v_has_pref boolean;
  v_expected text;
  m public.episode_media;
  v_qs text;
  v_lang text;
  v_track jsonb;
  v_audio_bw int;
  v_audio_codecs text;
  v_out text;
  t jsonb;
begin
  if p_episode is null or p_file is null or p_exp is null or p_sig is null
     or p_exp < v_now or p_exp > v_now + v_ttl + 600 then
    raise exception 'HLS_FORBIDDEN';
  end if;
  v_expected := public._hls_sig(p_episode, p_exp);
  if v_expected is null or v_expected <> p_sig then
    raise exception 'HLS_FORBIDDEN';
  end if;

  select * into m from public.episode_media where episode_id = p_episode;
  if not found then
    return null;
  end if;
  v_qs := '?exp=' || p_exp || '&sig=' || p_sig;

  if p_file = 'master.m3u8' then
    v_has_pref := v_pref_lang is not null
      and exists (select 1 from jsonb_array_elements(m.tracks) x where x->>'lang' = v_pref_lang);
    select max(coalesce((x->>'bandwidth')::int, 0)), min(coalesce(x->>'codecs', 'mp4a.40.2'))
      into v_audio_bw, v_audio_codecs
      from jsonb_array_elements(m.tracks) x;
    v_out := E'#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n';
    for t in select x from jsonb_array_elements(m.tracks) with ordinality as a(x, n) order by n loop
      v_out := v_out || '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud"'
        || ',LANGUAGE="' || coalesce(nullif(t->>'hls_lang', ''), t->>'lang') || '"'
        || ',NAME="' || replace(t->>'name', '"', '''') || '"'
        || ',DEFAULT=' || case
            when (v_has_pref and (t->>'lang') = v_pref_lang)
              or (not v_has_pref and coalesce((t->>'default')::boolean, false))
            then 'YES' else 'NO' end
        || ',AUTOSELECT=YES'
        || coalesce(',CHANNELS="' || (t->>'channels') || '"', '')
        || ',URI="audio-' || (t->>'lang') || '.m3u8' || v_qs || '"' || E'\n';
    end loop;
    v_out := v_out || '#EXT-X-STREAM-INF:BANDWIDTH='
      || (coalesce((m.video->>'bandwidth')::int, 2000000) + coalesce(v_audio_bw, 160000))
      || ',CODECS="' || coalesce(m.video->>'codecs', 'avc1.64001f') || ',' || v_audio_codecs || '"'
      || coalesce(',RESOLUTION=' || (m.video->>'resolution'), '')
      || coalesce(',FRAME-RATE=' || to_char((m.video->>'frame_rate')::numeric, 'FM990.000'), '')
      || ',AUDIO="aud"' || E'\n'
      || 'video.m3u8' || v_qs || E'\n';
    return v_out;
  end if;

  if p_file = 'video.m3u8' then
    return replace(m.video->>'playlist', '{{URI}}',
                   public._cdn_signed_url(m.base_path || '/' || (m.video->>'file')));
  end if;

  v_lang := substring(p_file from '^audio-([a-z0-9_-]{1,24})\.m3u8$');
  if v_lang is not null then
    select x into v_track from jsonb_array_elements(m.tracks) x where x->>'lang' = v_lang;
    if v_track is null then
      return null;
    end if;
    return replace(v_track->>'playlist', '{{URI}}',
                   public._cdn_signed_url(m.base_path || '/' || (v_track->>'file')));
  end if;

  v_lang := substring(p_file from '^sub-([a-z0-9_-]{1,24})\.vtt$');
  if v_lang is not null then
    select x->>'subtitle' into v_out from jsonb_array_elements(m.tracks) x where x->>'lang' = v_lang;
    return v_out;
  end if;

  return null;
end;
$$;

revoke all on function public.hls_playlist(uuid, text, bigint, text, text) from public, anon, authenticated;
grant execute on function public.hls_playlist(uuid, text, bigint, text, text) to service_role;

-- ---------------------------------------------------------------- _video_meta

create or replace function public._video_meta(e public.episodes, d public.dramas, p_unlocked boolean)
returns json
language sql stable security definer set search_path = '' as $$
  with m as materialized (
    select * from public.episode_media where episode_id = e.id
  ),
  hls_ctx as materialized (
    select
      c.v_base,
      c.v_expires,
      case when c.v_base is not null then public._hls_sig(e.id, c.v_expires) end as v_sig
    from (
      select
        nullif(rtrim(btrim(coalesce(public._setting('hls_base_url') #>> '{}', '')), '/'), '') as v_base,
        (ceil((extract(epoch from now())
          + coalesce((public._setting('cdn_link_ttl_seconds') #>> '{}')::numeric::int, 21600)) / 600) * 600)::bigint as v_expires
      where p_unlocked and exists (select 1 from m)
    ) c
  )
  select json_build_object(
    'vid', e.id,
    'drama_id', d.id,
    'order', e.episode_number,
    'vip', not p_unlocked,
    'play_url', case when p_unlocked then
                  case when exists (select 1 from m) then (
                    select case when h.v_base is not null and h.v_sig is not null then
                             h.v_base || '/' || e.id || '/master.m3u8?exp=' || h.v_expires || '&sig=' || h.v_sig
                           end
                    from hls_ctx h
                  )
                  else coalesce(public._cdn_signed_url(e.video_path), e.video_url) end
                end,
    -- app hiển thị tiếng Nga: "<tên phim> — серия 3" ("серия" = "tập")
    'caption', coalesce(e.title, d.title || ' — серия ' || e.episode_number),
    'duration', e.duration_seconds,
    'cover_url', coalesce(e.cover_url, d.cover_url),
    'play_times', e.play_count,
    'drama_title', d.title,
    'width', coalesce(e.width, case when d.orientation = 0 then 1080 else 1920 end),
    'height', coalesce(e.height, case when d.orientation = 0 then 1920 else 1080 end),
    'like', e.like_count,
    'comment', e.comment_count,
    'price', d.episode_price,
    'audio_tracks', coalesce((
      select json_agg(json_build_object(
               'lang', t.x->>'lang',
               -- LANGUAGE của track trong master playlist (trình phát báo lại mã này)
               'hls_lang', coalesce(nullif(t.x->>'hls_lang', ''), t.x->>'lang'),
               'name', t.x->>'name',
               'default', coalesce((t.x->>'default')::boolean, false)) order by t.n)
        from m, jsonb_array_elements(m.tracks) with ordinality as t(x, n)), '[]'::json),
    'subtitles', case when p_unlocked then coalesce((
      select json_agg(json_build_object(
               'lang', t.x->>'lang',
               'name', t.x->>'name',
               'url', (
                 select case when h.v_base is not null and h.v_sig is not null then
                          h.v_base || '/' || e.id || '/sub-' || (t.x->>'lang') || '.vtt?exp=' || h.v_expires || '&sig=' || h.v_sig
                        end
                 from hls_ctx h
               )) order by t.n)
        from m, jsonb_array_elements(m.tracks) with ordinality as t(x, n)
       where coalesce(t.x->>'subtitle', '') <> ''), '[]'::json) else '[]'::json end
  )
$$;

revoke execute on function public._video_meta(public.episodes, public.dramas, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------- refresh_episode_play_url

create or replace function public.refresh_episode_play_url(p_drama_id uuid, p_episode_id uuid)
returns json
language sql stable security definer set search_path = '' as $$
  select public._video_meta(
    e, d,
    e.episode_number <= d.free_episodes
      or public._is_vip(auth.uid())
      or exists (select 1 from public.unlocks u
                 where u.user_id = auth.uid() and u.episode_id = e.id)
  )
  from public.dramas d
  join public.episodes e on e.drama_id = d.id
  where d.id = p_drama_id and e.id = p_episode_id and d.is_published
$$;

revoke all on function public.refresh_episode_play_url(uuid, uuid) from public;
grant execute on function public.refresh_episode_play_url(uuid, uuid) to anon, authenticated;
