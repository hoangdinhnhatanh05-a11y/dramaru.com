-- Trang quản trị (web/admin): chủ app đăng nhập bằng email như người xem thường,
-- nhưng được gọi các hàm admin_* bên dưới để thêm/sửa phim, tập và cài đặt CDN.
-- Ai là admin: bảng admin_users, thêm bằng backend/scripts/add-admin.mjs (không tự đăng ký được).
--
-- Upload video KHÔNG đi qua database: edge function admin-upload ký link PUT cho
-- Yandex Object Storage (docs/admin-panel.md), trình duyệt đẩy file thẳng lên bucket,
-- rồi gọi admin_upsert_episode() để lưu video_path. Server chỉ ký link phát cho khán giả
-- đã mở khóa, như cũ: _video_meta() trong migration 20261024000100_cdn_signed_urls.sql.

-- ---------------------------------------------------------------- ai là admin

create table public.admin_users (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  created_at timestamptz not null default now()
);

-- RLS bật nhưng không có policy: chỉ service role / postgres đọc được trực tiếp,
-- người dùng thường chỉ "hỏi" qua hàm is_admin() bên dưới.
alter table public.admin_users enable row level security;

-- dùng bên trong các hàm admin_*; không ai cần gọi trực tiếp
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select auth.uid() is not null and exists (
    select 1 from public.admin_users where user_id = auth.uid())
$$;

revoke execute on function public.is_admin() from public, anon, authenticated;

-- ---------------------------------------------------------------- phim

create or replace function public.admin_list_dramas() returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  return coalesce(
    (select json_agg(t order by t.sort_order, t.created_at)
     from (
       select d.id, d.title, d.description, d.cover_url, d.orientation, d.free_episodes,
              d.episode_price, d.tags, d.sections, d.is_published, d.sort_order, d.created_at,
              (select count(*) from public.episodes e where e.drama_id = d.id)::int as episode_count,
              (select max(e.episode_number) from public.episodes e where e.drama_id = d.id) as last_episode,
              -- một video_path mẫu để trang quản trị giữ nguyên thư mục của phim khi thêm tập
              (select min(e.video_path) from public.episodes e where e.drama_id = d.id) as sample_video_path
       from public.dramas d
     ) t),
    '[]'::json);
end;
$$;

create or replace function public.admin_upsert_drama(
  p_id           uuid default null,
  p_title        text default null,
  p_description  text default '',
  p_cover_url    text default null,
  p_orientation  smallint default 0,
  p_free_episodes int default 5,
  p_episode_price int default 10,
  p_tags         text[] default '{}',
  p_sections     text[] default '{}',
  p_is_published boolean default true,
  p_sort_order   int default 0
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_title is null or btrim(p_title) = '' then
    raise exception 'TITLE_REQUIRED' using errcode = '22023';
  end if;

  if p_id is null then
    insert into public.dramas (title, description, cover_url, orientation, free_episodes,
                               episode_price, tags, sections, is_published, sort_order)
    values (btrim(p_title), coalesce(p_description, ''), p_cover_url, p_orientation,
            p_free_episodes, p_episode_price, p_tags, p_sections, p_is_published, p_sort_order)
    returning id into v_id;
  else
    update public.dramas set
      title = btrim(p_title), description = coalesce(p_description, ''), cover_url = p_cover_url,
      orientation = p_orientation, free_episodes = p_free_episodes, episode_price = p_episode_price,
      tags = p_tags, sections = p_sections, is_published = p_is_published, sort_order = p_sort_order
    where id = p_id
    returning id into v_id;
    if v_id is null then raise exception 'DRAMA_NOT_FOUND' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end;
$$;

-- xóa phim: các tập, lượt mở khóa, bình luận... đi theo (foreign key on delete cascade)
create or replace function public.admin_delete_drama(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  delete from public.dramas where id = p_id;
  if not found then raise exception 'DRAMA_NOT_FOUND' using errcode = 'P0002'; end if;
end;
$$;

-- ---------------------------------------------------------------- tập

create or replace function public.admin_list_episodes(p_drama_id uuid) returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  return coalesce(
    (select json_agg(t order by t.episode_number)
     from (
       select e.id, e.drama_id, e.episode_number, e.title, e.video_path, e.video_url,
              e.cover_url, e.duration_seconds, e.width, e.height,
              e.play_count, e.like_count, e.comment_count
       from public.episodes e
       where e.drama_id = p_drama_id
     ) t),
    '[]'::json);
end;
$$;

create or replace function public.admin_upsert_episode(
  p_drama_id        uuid,
  p_episode_number  int,
  p_title           text default null,
  p_video_path      text default null,
  p_video_url       text default null,
  p_cover_url       text default null,
  p_duration_seconds numeric default null,
  p_width           int default null,
  p_height          int default null
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  -- video hoặc là file trên bucket (server ký link CDN), hoặc là link công khai có sẵn; chọn một
  if p_video_path is not null and p_video_url is not null then
    raise exception 'TWO_VIDEO_SOURCES' using errcode = '22023';
  end if;
  if p_video_path is null and p_video_url is null then
    raise exception 'NO_VIDEO_SOURCE' using errcode = '22023';
  end if;
  -- cùng quy tắc với ràng buộc episodes_video_path_check: báo lỗi dễ đọc thay vì check violation
  if p_video_path is not null and p_video_path !~ '^[A-Za-z0-9_-][A-Za-z0-9._-]*(/[A-Za-z0-9_-][A-Za-z0-9._-]*)*$' then
    raise exception 'BAD_VIDEO_PATH' using errcode = '22023';
  end if;
  if p_episode_number is null or p_episode_number < 1 then
    raise exception 'BAD_EPISODE_NUMBER' using errcode = '22023';
  end if;
  if not exists (select 1 from public.dramas where id = p_drama_id) then
    raise exception 'DRAMA_NOT_FOUND' using errcode = 'P0002';
  end if;

  insert into public.episodes (drama_id, episode_number, title, video_path, video_url,
                               cover_url, duration_seconds, width, height)
  values (p_drama_id, p_episode_number, nullif(btrim(coalesce(p_title, '')), ''), p_video_path,
          p_video_url, p_cover_url, p_duration_seconds, p_width, p_height)
  on conflict (drama_id, episode_number) do update set
    title = excluded.title, video_path = excluded.video_path, video_url = excluded.video_url,
    cover_url = excluded.cover_url, duration_seconds = excluded.duration_seconds,
    width = excluded.width, height = excluded.height
  returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.admin_delete_episode(p_episode_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  delete from public.episodes where id = p_episode_id;
  if not found then raise exception 'EPISODE_NOT_FOUND' using errcode = 'P0002'; end if;
end;
$$;

-- ---------------------------------------------------------------- cài đặt CDN

-- Trả lại cài đặt cho trang quản trị. Khóa bí mật chỉ báo "đã đặt hay chưa",
-- không bao giờ trả lại giá trị (app thường cũng không đọc được dòng này).
create or replace function public.admin_get_cdn_settings() returns json
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  return json_build_object(
    'base_url', coalesce((select s.value #>> '{}' from public.app_settings s where s.key = 'cdn_base_url'), ''),
    'ttl_seconds', coalesce((select (s.value #>> '{}')::int from public.app_settings s where s.key = 'cdn_link_ttl_seconds'), 21600),
    'token_set', coalesce((select s.value #>> '{}' <> '' from public.app_settings s where s.key = 'cdn_secure_token'), false));
end;
$$;

-- null = không đổi; token rỗng '' = xóa khóa (tắt chế độ link ký)
create or replace function public.admin_set_cdn_settings(
  p_base_url   text default null,
  p_ttl_seconds int default null,
  p_token      text default null
) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_base_url is not null and p_base_url <> ''
     and p_base_url !~ '^https?://[^/?#[:space:]]+(/[^?#[:space:]]*)?$' then
    raise exception 'BAD_BASE_URL' using errcode = '22023';
  end if;
  if p_ttl_seconds is not null and (p_ttl_seconds < 60 or p_ttl_seconds > 604800) then
    raise exception 'BAD_TTL' using errcode = '22023';
  end if;
  if p_token is not null and p_token <> '' and char_length(p_token) not between 6 and 32 then
    raise exception 'BAD_TOKEN' using errcode = '22023';
  end if;

  if p_base_url is not null then
    insert into public.app_settings (key, value) values ('cdn_base_url', to_jsonb(p_base_url))
    on conflict (key) do update set value = excluded.value;
  end if;
  if p_ttl_seconds is not null then
    insert into public.app_settings (key, value) values ('cdn_link_ttl_seconds', to_jsonb(p_ttl_seconds))
    on conflict (key) do update set value = excluded.value;
  end if;
  if p_token is not null then
    insert into public.app_settings (key, value) values ('cdn_secure_token', to_jsonb(p_token))
    on conflict (key) do update set value = excluded.value;
  end if;
end;
$$;

-- ---------------------------------------------------------------- quyền gọi

-- mặc định Postgres cho PUBLIC chạy mọi hàm: thu lại, chỉ admin đã đăng nhập được gọi
revoke execute on function public.admin_list_dramas() from public, anon;
grant execute on function public.admin_list_dramas() to authenticated;
revoke execute on function public.admin_upsert_drama(uuid, text, text, text, smallint, int, int, text[], text[], boolean, int) from public, anon;
grant execute on function public.admin_upsert_drama(uuid, text, text, text, smallint, int, int, text[], text[], boolean, int) to authenticated;
revoke execute on function public.admin_delete_drama(uuid) from public, anon;
grant execute on function public.admin_delete_drama(uuid) to authenticated;
revoke execute on function public.admin_list_episodes(uuid) from public, anon;
grant execute on function public.admin_list_episodes(uuid) to authenticated;
revoke execute on function public.admin_upsert_episode(uuid, int, text, text, text, text, numeric, int, int) from public, anon;
grant execute on function public.admin_upsert_episode(uuid, int, text, text, text, text, numeric, int, int) to authenticated;
revoke execute on function public.admin_delete_episode(uuid) from public, anon;
grant execute on function public.admin_delete_episode(uuid) to authenticated;
revoke execute on function public.admin_get_cdn_settings() from public, anon;
grant execute on function public.admin_get_cdn_settings() to authenticated;
revoke execute on function public.admin_set_cdn_settings(text, int, text) from public, anon;
grant execute on function public.admin_set_cdn_settings(text, int, text) to authenticated;
