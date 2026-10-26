-- Link video có chữ ký qua Yandex Cloud CDN (secure token).
-- Video nằm trong bucket riêng tư của Yandex Object Storage, khán giả chỉ tải được qua CDN
-- bằng link có hạn dùng: https://<tên miền CDN>/<video_path>?md5=<token>&expires=<unix>.
-- Server chỉ ký link cho tập đã mở khóa; tập đang khóa vẫn không có link (play_url = null).
-- Định dạng chữ ký theo tài liệu Yandex (dạng không giới hạn theo IP của người xem):
--   https://yandex.cloud/ru/docs/cdn/concepts/secure-tokens
--   https://yandex.cloud/ru/docs/cdn/operations/resources/enable-secure-token

create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------- tập phim

-- đường dẫn file trong bucket, ví dụ 'videos/taynaya-zhena/ep-001.mp4' (không có '/' đầu).
-- Có video_path và đã cài CDN thì app nhận link CDN đã ký; nếu không thì dùng video_url như cũ.
alter table public.episodes add column video_path text;
alter table public.episodes alter column video_url drop not null;
alter table public.episodes add constraint episodes_video_source_check
  check (video_url is not null or video_path is not null);
-- chỉ chữ Latinh, số, '.', '_', '-' và '/': link không cần mã hóa %, nên đường dẫn được ký
-- trùng từng ký tự với đường dẫn CDN nhận được; cấm '/' đầu, '//', '.' và '..'
alter table public.episodes add constraint episodes_video_path_check
  check (char_length(video_path) <= 1024
         and video_path ~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$');

-- ---------------------------------------------------------------- cài đặt CDN

insert into public.app_settings (key, value, description) values
  ('cdn_base_url', '""',
   'Tên miền CDN phát video, có https://, ví dụ "https://video.example.ru". Để "" thì chưa dùng CDN: app phát theo video_url'),
  ('cdn_secure_token', '""',
   'BÍ MẬT. "Секретный ключ" (6–32 ký tự) đã nhập ở Cloud CDN → "Доступ по защищённому токену". App không đọc được dòng này'),
  ('cdn_link_ttl_seconds', '21600',
   'Link video còn dùng được bao nhiêu giây kể từ lúc app lấy danh sách tập (mặc định 6 giờ)')
on conflict (key) do nothing;

-- Sửa sai trong trang quản trị sẽ bị từ chối ngay khi lưu, thay vì link video hỏng âm thầm.
alter table public.app_settings add constraint app_settings_cdn_values_check check (
  case key
    when 'cdn_base_url' then
      case when jsonb_typeof(value) = 'string'
           then value #>> '{}' = '' or value #>> '{}' ~ '^https?://[^/?#[:space:]]+(/[^?#[:space:]]*)?$'
           else false end
    when 'cdn_secure_token' then
      case when jsonb_typeof(value) = 'string'
           then value #>> '{}' = '' or char_length(value #>> '{}') between 6 and 32
           else false end
    when 'cdn_link_ttl_seconds' then
      case when jsonb_typeof(value) = 'number'
           then (value #>> '{}')::numeric between 60 and 604800
           else false end
    else true
  end);

-- app_settings hiện không có policy nào cho app đọc/ghi. Policy "restrictive" này giữ khóa CDN
-- kín cả khi sau này có migration mở quyền đọc các cài đặt khác cho app.
create policy "app không bao giờ đọc hay sửa khóa CDN" on public.app_settings
  as restrictive for all to anon, authenticated
  using (key <> 'cdn_secure_token')
  with check (key <> 'cdn_secure_token');

-- ---------------------------------------------------------------- ký link

-- token = MD5 nhị phân của chuỗi "<expires><path> <secret>", mã Base64, đổi '+/' thành '-_',
-- bỏ '=' ở cuối. Giống hệt ví dụ PHP/Python/OpenSSL trong tài liệu Yandex.
create or replace function public._cdn_token(p_path text, p_expires bigint, p_secret text) returns text
language sql immutable set search_path = '' as $$
  select rtrim(translate(encode(extensions.digest(p_expires::text || p_path || ' ' || p_secret, 'md5'), 'base64'),
                         E'+/\n', '-_'), '=')
$$;

-- link CDN đã ký cho một file trong bucket; null nếu chưa cài CDN (khi đó app dùng video_url)
create or replace function public._cdn_signed_url(p_video_path text) returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  v_base text := nullif(rtrim(btrim(coalesce(public._setting('cdn_base_url') #>> '{}', '')), '/'), '');
  v_secret text := nullif(public._setting('cdn_secure_token') #>> '{}', '');
  v_ttl int := coalesce((public._setting('cdn_link_ttl_seconds') #>> '{}')::numeric::int, 21600);
  v_host text;
  v_path text;
  v_expires bigint;
begin
  if p_video_path is null or v_base is null or v_secret is null then
    return null;
  end if;
  -- CDN kiểm tra chữ ký theo phần đường dẫn sau tên miền (kể cả thư mục con nếu cdn_base_url có)
  v_host := substring(v_base from '^[A-Za-z][A-Za-z0-9+.-]*://[^/]+');
  v_path := substr(v_base, char_length(v_host) + 1) || '/' || ltrim(p_video_path, '/');
  -- làm tròn lên mốc 10 phút: trong cùng 10 phút app nhận lại đúng link cũ nên bộ nhớ đệm
  -- video vẫn dùng được; link sống từ ttl đến ttl + 10 phút
  v_expires := (ceil((extract(epoch from now()) + v_ttl) / 600) * 600)::bigint;
  return v_host || v_path || '?md5=' || public._cdn_token(v_path, v_expires, v_secret)
         || '&expires=' || v_expires;
end;
$$;

revoke execute on function public._cdn_token(text, bigint, text) from public, anon, authenticated;
revoke execute on function public._cdn_signed_url(text) from public, anon, authenticated;

-- Tài liệu Yandex che mất token của link mẫu (md5=xu7AXOAOQ********Ua0xw), nên hai giá trị dưới
-- đây được tính bằng đúng lệnh OpenSSL trong tài liệu, ví dụ:
--   echo -n 1701609223/files/image.jpg' 'secret_key | openssl md5 -binary | openssl base64 | tr +/ -_ | tr -d =
-- Giá trị thứ hai có cả '+' và '/' trong Base64 gốc để kiểm tra bước đổi ký tự.
do $$
begin
  if public._cdn_token('/files/image.jpg', 1701609223, 'secret_key') <> 'TXbysWItV_XS-IjoJ6ykXQ'
     or public._cdn_token('/videos/taynaya-zhena-milliardera/ep-001.mp4', 1700000010, 'Sekret_Kluch42')
        <> 'Stfj-CBaV6_rhyvgomQw4A' then
    raise exception 'CDN_TOKEN_SELF_TEST_FAILED';
  end if;
end;
$$;

-- ---------------------------------------------------------------- thông tin tập

-- Giữ nguyên chữ ký hàm và định dạng VideoMeta; đổi play_url: tập đã mở khóa có
-- video_path thì trả link CDN đã ký, không thì video_url. Tập đang khóa: play_url = null.
-- get_drama_list() và get_drama_feed() gọi hàm này nên tự nhận link đã ký.
create or replace function public._video_meta(e public.episodes, d public.dramas, p_unlocked boolean)
returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'vid', e.id,
    'drama_id', d.id,
    'order', e.episode_number,
    'vip', not p_unlocked,
    'play_url', case when p_unlocked then coalesce(public._cdn_signed_url(e.video_path), e.video_url) end,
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
    'price', d.episode_price
  )
$$;

revoke execute on function public._video_meta(public.episodes, public.dramas, boolean) from public, anon, authenticated;
