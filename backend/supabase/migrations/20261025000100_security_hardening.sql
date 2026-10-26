-- Siết bảo mật sau đợt rà soát thủ công (xem static_analysis_semgrep_1/REVIEW-ROUND2.md):
--   R2-2: record_play() trước đây để EXECUTE cho cả anon (mặc định PUBLIC của Postgres),
--         nên ai có anon key cũng bơm được play_count tùy ý. Giờ chỉ authenticated gọi;
--         app luôn có JWT (kể cả tài khoản khách), còn người xem web chưa đăng nhập
--         không còn được đếm lượt xem (watch.js đã nuốt lỗi một cách im lặng).
--   R2-3: add_comment() không giới hạn tần suất → spam bình luận. Giới hạn 10 bình luận
--         mỗi giờ cho mỗi người, theo đúng mẫu record_consent (khóa advisory + đếm).
--   R2-4: search_dramas() không chặn độ dài chuỗi tìm kiếm → quét rộng vô ích. Giới hạn
--         100 ký tự sau khi cắt khoảng trắng.

-- R2-2: chỉ người có phiên (app guest trở lên) được đếm lượt xem
revoke execute on function public.record_play(uuid) from public, anon;
grant execute on function public.record_play(uuid) to authenticated;

-- R2-3: giữ nguyên chữ ký; thêm giới hạn tần suất
create or replace function public.add_comment(p_episode_id uuid, p_content text) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_name text;
begin
  -- chống spam: tối đa 10 bình luận mỗi giờ cho mỗi người dùng (khóa theo user để hai
  -- lần gọi cùng lúc không cùng lọt qua bước đếm, giống record_consent)
  perform pg_advisory_xact_lock(hashtextextended('comments:' || v_uid::text, 0));
  if (select count(*) from public.comments
       where user_id = v_uid and created_at > now() - interval '1 hour') >= 10 then
    raise exception 'TOO_MANY_REQUESTS';
  end if;

  select display_name into v_name from public.profiles where id = v_uid;
  insert into public.comments (episode_id, user_id, display_name, content)
  values (p_episode_id, v_uid, coalesce(v_name, 'Зритель'), btrim(p_content));
  update public.episodes set comment_count = comment_count + 1 where id = p_episode_id;
  return json_build_object('ok', true);
end;
$$;

-- R2-4: giữ nguyên chữ ký (kể cả p_include_adult); cắt chuỗi tìm kiếm còn tối đa 100 ký tự
create or replace function public.search_dramas(p_query text, p_include_adult boolean default false)
returns json
language sql stable security definer set search_path = '' as $$
  with raw as (select left(btrim(coalesce(p_query, '')), 100) as v),
       q as (select '%' || extensions.unaccent(lower(v)) || '%' as pattern from raw)
  select coalesce(json_agg(public._drama_meta(d) order by d.play_count desc), '[]'::json)
  from public.dramas d, q, raw
  where d.is_published
    and (coalesce(p_include_adult, false) or d.age_rating < 18)
    and char_length(raw.v) > 0
    and (extensions.unaccent(lower(d.title)) like q.pattern
         or extensions.unaccent(lower(array_to_string(d.tags, ' '))) like q.pattern)
$$;
