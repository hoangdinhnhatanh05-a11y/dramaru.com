-- Chữ tiếng Nga còn sót trong dữ liệu do server tạo ra, cho người xem ở Nga.
-- Đã làm ở các migration trước: chú thích tập '<tên phim> — серия N' (_video_meta, 20261024000100),
-- tên gói và giá bằng rúp (20261024000200), tên mặc định 'Зритель XXXXXX' (20261024000300).

-- ---------------------------------------------------------------- bình luận

-- tên dự phòng khi người bình luận không còn hồ sơ: 'Зритель' thay cho 'Khán giả'
create or replace function public.add_comment(p_episode_id uuid, p_content text) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_name text;
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;
  select display_name into v_name from public.profiles where id = v_uid;
  insert into public.comments (episode_id, user_id, display_name, content)
  values (p_episode_id, v_uid, coalesce(v_name, 'Зритель'), btrim(p_content));
  update public.episodes set comment_count = comment_count + 1 where id = p_episode_id;
  return json_build_object('ok', true);
end;
$$;
revoke execute on function public.add_comment(uuid, text) from public, anon;
grant execute on function public.add_comment(uuid, text) to authenticated;

update public.comments set display_name = 'Зритель' where display_name = 'Khán giả';

-- ---------------------------------------------------------------- ngày điểm danh

-- Ngày điểm danh mới bắt đầu lúc 0 giờ theo giờ Moskva thay vì giờ Việt Nam (20 giờ ở Moskva).
-- Chỉ đổi khi chủ app chưa tự sửa múi giờ trong app_settings.
update public.app_settings
   set value = '"Europe/Moscow"'
 where key = 'timezone' and value = '"Asia/Ho_Chi_Minh"'::jsonb;

create or replace function public._today() returns date
language sql stable security definer set search_path = '' as $$
  select (now() at time zone coalesce(public._setting('timezone') #>> '{}', 'Europe/Moscow'))::date
$$;
revoke execute on function public._today() from public, anon, authenticated;
