-- Nhãn tuổi cho từng phim (436-ФЗ): 0+, 6+, 12+, 16+, 18+. Mặc định 16 = nhãn chung của dịch vụ.
-- Web và app hiện nhãn trên thẻ phim, trang phim và góc trình phát; phim 18+ hỏi xác nhận tuổi.
alter table public.dramas
  add column age_rating smallint not null default 16 check (age_rating in (0, 6, 12, 16, 18));

create or replace function public._drama_meta(d public.dramas) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'drama_id', d.id,
    'drama_title', d.title,
    'drama_description', d.description,
    'drama_play_times', d.play_count,
    'drama_cover_url', d.cover_url,
    'new_release', d.created_at > now() - interval '14 days',
    'drama_length', (select count(*) from public.episodes e where e.drama_id = d.id),
    'drama_video_orientation', d.orientation,
    'free_episodes', d.free_episodes,
    'episode_price', d.episode_price,
    'tags', d.tags,
    'season_group', d.season_group,
    'season_number', d.season_number,
    'age_rating', d.age_rating
  )
$$;
revoke execute on function public._drama_meta(public.dramas) from public, anon, authenticated;
