-- Phim lồng tiếng nhiều ngôn ngữ, phát bằng HLS.
--
-- Mỗi tập lưu video MỘT lần (không tiếng) và mỗi ngôn ngữ một track âm thanh riêng
-- (tiếng nền + giọng của ngôn ngữ đó), cùng phụ đề WebVTT. App/web nhận một master playlist
-- có nhóm âm thanh: chọn ngôn ngữ = chọn track âm thanh (đổi ngay, không tải lại video);
-- phụ đề là file riêng, bật/tắt tuỳ người xem.
--
-- File media nằm trong bucket video, sau CDN có chữ ký như video cũ. Playlist thì không để
-- trong bucket: link CDN đã ký thay đổi theo thời gian, nên hàm hls_playlist() dưới đây
-- dựng playlist lúc app hỏi, thay chỗ {{URI}} bằng link CDN đã ký (Edge Function "hls"
-- chỉ chuyển request HTTP sang hàm này). Media playlist dùng EXT-X-BYTERANGE trên một file
-- duy nhất cho mỗi track, nên mỗi track chỉ cần MỘT link đã ký.
--
-- Dữ liệu do media-sync (deploy/media-sync) ghi qua media_sync_upsert().

-- ---------------------------------------------------------------- phim theo nguồn

-- Thư mục phim ở nguồn, ví dụ 'xiaohongshu/3000_Loyal_Men_Saved_My_Factory'. media-sync
-- nhận phim theo khoá này; phim tạo tay trong /admin/ để trống.
alter table public.dramas add column source_key text;
create unique index dramas_source_key_key on public.dramas (source_key) where source_key is not null;

-- ---------------------------------------------------------------- media của tập

create table public.episode_media (
  episode_id uuid primary key references public.episodes(id) on delete cascade,
  -- thư mục trong bucket chứa file media của tập (mỗi lần xử lý lại là một thư mục mới,
  -- vì CDN giữ bản cũ tới 30 ngày)
  base_path text not null check (
    char_length(base_path) <= 512
    and base_path ~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$'),
  -- {"file","playlist","bandwidth","codecs","resolution","frame_rate"}
  video jsonb not null check (
    jsonb_typeof(video) = 'object'
    and video->>'file' ~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*$'
    and video->>'playlist' like '#EXTM3U%'),
  -- [{"lang","hls_lang","name","default","file","playlist","codecs","bandwidth","channels","subtitle"}]
  tracks jsonb not null check (jsonb_typeof(tracks) = 'array' and jsonb_array_length(tracks) >= 1),
  -- mã của các file nguồn (ETag); media-sync xử lý lại khi mã đổi
  source_fingerprint text not null,
  updated_at timestamptz not null default now()
);

-- chỉ server (service_role, hàm security definer) đọc/ghi; app nhận dữ liệu qua _video_meta()
alter table public.episode_media enable row level security;
revoke all on public.episode_media from anon, authenticated;

create or replace function public._episode_media_tracks_ok(p_tracks jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(bool_and(
           t->>'lang' ~ '^[a-z0-9_-]{1,24}$'
           and t->>'file' ~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*$'
           and t->>'playlist' like '#EXTM3U%'
           and coalesce(t->>'name', '') <> ''),
         false)
     and count(distinct t->>'lang') = count(*)
  from jsonb_array_elements(p_tracks) t
$$;

alter table public.episode_media add constraint episode_media_tracks_valid
  check (public._episode_media_tracks_ok(tracks));

-- ---------------------------------------------------------------- cài đặt

insert into public.app_settings (key, value, description) values
  ('hls_base_url', '""',
   'Địa chỉ Edge Function phát playlist HLS, ví dụ "https://api.example.ru/functions/v1/hls". '
   'Để "" thì tập lồng tiếng (có trong episode_media) chưa phát được')
on conflict (key) do nothing;

alter table public.app_settings add constraint app_settings_hls_values_check check (
  key <> 'hls_base_url'
  or (jsonb_typeof(value) = 'string'
      and (value #>> '{}' = '' or value #>> '{}' ~ '^https?://[^/?#[:space:]]+(/[^?#[:space:]]*)?$'))
);

-- ---------------------------------------------------------------- ký link playlist

-- Chữ ký cho mọi playlist/phụ đề của một tập: HMAC-SHA256("hls:<episode>:<expires>") bằng
-- khoá CDN (cdn_secure_token, app không đọc được), Base64 URL không '='. Chỉ ai được
-- _video_meta() trả link (tập đã mở khoá) mới có chữ ký.
create or replace function public._hls_sig(p_episode uuid, p_expires bigint) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_secret text := nullif(public._setting('cdn_secure_token') #>> '{}', '');
begin
  if v_secret is null then
    return null;
  end if;
  return rtrim(translate(encode(extensions.hmac('hls:' || p_episode || ':' || p_expires, v_secret, 'sha256'),
                                'base64'), E'+/\n', '-_'), '=');
end;
$$;

-- link tới một file của Edge Function "hls"; null khi chưa cài hls_base_url hoặc khoá CDN
create or replace function public._hls_url(p_episode uuid, p_file text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_base text := nullif(rtrim(btrim(coalesce(public._setting('hls_base_url') #>> '{}', '')), '/'), '');
  v_ttl int := coalesce((public._setting('cdn_link_ttl_seconds') #>> '{}')::numeric::int, 21600);
  v_expires bigint;
  v_sig text;
begin
  if v_base is null then
    return null;
  end if;
  -- làm tròn lên mốc 10 phút như _cdn_signed_url(): trong 10 phút app nhận lại đúng link cũ
  v_expires := (ceil((extract(epoch from now()) + v_ttl) / 600) * 600)::bigint;
  v_sig := public._hls_sig(p_episode, v_expires);
  if v_sig is null then
    return null;
  end if;
  return v_base || '/' || p_episode || '/' || p_file || '?exp=' || v_expires || '&sig=' || v_sig;
end;
$$;

revoke execute on function public._hls_sig(uuid, bigint) from public, anon, authenticated;
revoke execute on function public._hls_url(uuid, text) from public, anon, authenticated;

-- Dựng nội dung một file HLS của tập. Edge Function "hls" gọi bằng service_role.
--   master.m3u8          nhóm âm thanh "aud" (mỗi ngôn ngữ một dòng) + video
--   video.m3u8           playlist video, link CDN đã ký
--   audio-<lang>.m3u8    playlist âm thanh của ngôn ngữ đó
--   sub-<lang>.vtt       phụ đề WebVTT
-- Chữ ký sai/hết hạn: lỗi HLS_FORBIDDEN. Không có tập/file: null.
create or replace function public.hls_playlist(p_episode uuid, p_file text, p_exp bigint, p_sig text)
returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_ttl int := coalesce((public._setting('cdn_link_ttl_seconds') #>> '{}')::numeric::int, 21600);
  v_now bigint := extract(epoch from now())::bigint;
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
    select max(coalesce((x->>'bandwidth')::int, 0)), min(coalesce(x->>'codecs', 'mp4a.40.2'))
      into v_audio_bw, v_audio_codecs
      from jsonb_array_elements(m.tracks) x;
    v_out := E'#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-INDEPENDENT-SEGMENTS\n';
    for t in select x from jsonb_array_elements(m.tracks) with ordinality as a(x, n) order by n loop
      v_out := v_out || '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud"'
        || ',LANGUAGE="' || coalesce(nullif(t->>'hls_lang', ''), t->>'lang') || '"'
        || ',NAME="' || replace(t->>'name', '"', '''') || '"'
        || ',DEFAULT=' || case when coalesce((t->>'default')::boolean, false) then 'YES' else 'NO' end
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

revoke execute on function public.hls_playlist(uuid, text, bigint, text) from public, anon, authenticated;
grant execute on function public.hls_playlist(uuid, text, bigint, text) to service_role;

-- ---------------------------------------------------------------- thông tin tập

-- Giữ nguyên chữ ký hàm và các trường cũ của VideoMeta, thêm:
--   audio_tracks  [{lang, hls_lang, name, default}]: ngôn ngữ có tiếng (cả khi tập đang khoá, để app
--                 hiện lựa chọn); thứ tự = thứ tự track trong master playlist
--   subtitles     [{lang, name, url}]: link phụ đề WebVTT đã ký, chỉ khi tập đã mở khoá
-- play_url: tập có episode_media thì là master playlist HLS (app cũ vẫn phát được, nghe
-- track mặc định); tập khác như cũ.
create or replace function public._video_meta(e public.episodes, d public.dramas, p_unlocked boolean)
returns json
language sql stable security definer set search_path = '' as $$
  with m as (select * from public.episode_media where episode_id = e.id)
  select json_build_object(
    'vid', e.id,
    'drama_id', d.id,
    'order', e.episode_number,
    'vip', not p_unlocked,
    'play_url', case when p_unlocked then
                  case when exists (select 1 from m) then public._hls_url(e.id, 'master.m3u8')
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
               'url', public._hls_url(e.id, 'sub-' || (t.x->>'lang') || '.vtt')) order by t.n)
        from m, jsonb_array_elements(m.tracks) with ordinality as t(x, n)
       where coalesce(t.x->>'subtitle', '') <> ''), '[]'::json) else '[]'::json end
  )
$$;

-- ---------------------------------------------------------------- media-sync

-- Trạng thái đã đồng bộ của một nguồn: media-sync so mã nguồn để biết tập nào cần xử lý.
create or replace function public.media_sync_state(p_source_prefix text)
returns table (source_key text, episode_number int, fingerprint text)
language sql stable security definer set search_path = '' as $$
  select d.source_key, e.episode_number, m.source_fingerprint
    from public.dramas d
    join public.episodes e on e.drama_id = d.id
    join public.episode_media m on m.episode_id = e.id
   where d.source_key like replace(replace(p_source_prefix, '_', '\_'), '%', '\%') || '%'
$$;

-- Ghi một tập đã xử lý. p:
--   source_key, title, title_final (true = tên lấy từ metadata, ghi đè tên cũ),
--   tags (text[], chỉ ghi khi phim chưa có thể loại), poster_url, publish (phim mới),
--   episode: {number, duration, width, height, cover_url, base_path, video, tracks, fingerprint}
create or replace function public.media_sync_upsert(p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_drama uuid;
  v_episode uuid;
  ep jsonb := p->'episode';
  v_tags text[] := coalesce(array(select jsonb_array_elements_text(coalesce(p->'tags', '[]'::jsonb))), '{}');
begin
  if coalesce(p->>'source_key', '') = '' or coalesce(p->>'title', '') = '' or ep is null then
    raise exception 'MEDIA_SYNC_BAD_PAYLOAD';
  end if;

  select id into v_drama from public.dramas where source_key = p->>'source_key' for update;
  if v_drama is null then
    insert into public.dramas (title, cover_url, tags, is_published, source_key)
    values (p->>'title', nullif(p->>'poster_url', ''), v_tags,
            coalesce((p->>'publish')::boolean, true), p->>'source_key')
    returning id into v_drama;
  else
    update public.dramas set
      title = case when coalesce((p->>'title_final')::boolean, false) then p->>'title' else title end,
      cover_url = coalesce(cover_url, nullif(p->>'poster_url', '')),
      tags = case when cardinality(tags) = 0 then v_tags else tags end
    where id = v_drama;
  end if;

  insert into public.episodes (drama_id, episode_number, video_path, duration_seconds, width, height, cover_url)
  values (v_drama, (ep->>'number')::int,
          (ep->>'base_path') || '/' || (ep->'video'->>'file'),
          (ep->>'duration')::numeric, (ep->>'width')::int, (ep->>'height')::int,
          nullif(ep->>'cover_url', ''))
  on conflict (drama_id, episode_number) do update set
    video_path = excluded.video_path,
    duration_seconds = excluded.duration_seconds,
    width = excluded.width,
    height = excluded.height,
    cover_url = coalesce(public.episodes.cover_url, excluded.cover_url)
  returning id into v_episode;

  insert into public.episode_media (episode_id, base_path, video, tracks, source_fingerprint, updated_at)
  values (v_episode, ep->>'base_path', ep->'video', ep->'tracks', ep->>'fingerprint', now())
  on conflict (episode_id) do update set
    base_path = excluded.base_path,
    video = excluded.video,
    tracks = excluded.tracks,
    source_fingerprint = excluded.source_fingerprint,
    updated_at = now();

  return v_episode;
end;
$$;

revoke execute on function public.media_sync_state(text) from public, anon, authenticated;
revoke execute on function public.media_sync_upsert(jsonb) from public, anon, authenticated;
grant execute on function public.media_sync_state(text) to service_role;
grant execute on function public.media_sync_upsert(jsonb) to service_role;
