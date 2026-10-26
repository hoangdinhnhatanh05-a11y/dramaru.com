-- Phim nhiều phần: mỗi phần (Сезон N) là một phim riêng, các phần cùng một bộ
-- dùng chung season_group (chuỗi bất kỳ, ví dụ 'posledniy-kod'). Phim một phần để trống cả hai.

alter table public.dramas
  add column season_group text,
  add column season_number int check (season_number is null or season_number >= 1);
create index dramas_season_group_idx on public.dramas (season_group, season_number)
  where season_group is not null;

-- thêm thông tin phần vào mọi danh sách phim (trang chủ, tìm kiếm, tủ phim) để hiện nhãn «Сезон N»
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
    'season_number', d.season_number
  )
$$;
revoke execute on function public._drama_meta(public.dramas) from public, anon, authenticated;
