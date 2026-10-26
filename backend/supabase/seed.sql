-- Dữ liệu mẫu để chạy thử (tiếng Nga, như app). Video là các luồng HLS thử nghiệm công khai
-- (Mux, Apple), không phải phim thật: thay video_url bằng link phim của bạn
-- (hoặc video_path trong bucket, xem docs/video-pipeline.md).

with d as (
  insert into public.dramas (title, description, cover_url, orientation, free_episodes, episode_price, tags, sections, sort_order, play_count)
  values
    ('[Пример] Миллиардер и фиктивная жена', 'Пример сериала для проверки приложения. Замените его своим сериалом в панели управления.',
     'https://picsum.photos/seed/drama-1/540/760', 0, 3, 10, '{"Миллиардер","Романтика"}', '{"banner"}', 1, 125000),
    ('[Пример] Перерождение и месть', 'Пример сериала для проверки приложения.',
     'https://picsum.photos/seed/drama-2/540/760', 0, 3, 10, '{"Перерождение","Месть"}', '{"banner"}', 2, 98000),
    ('[Пример] Гениальный лекарь спускается с гор', 'Пример сериала для проверки приложения.',
     'https://picsum.photos/seed/drama-3/540/760', 0, 3, 10, '{"Лекарь","Боевик"}', '{"banner"}', 3, 76000),
    ('[Пример] Брак по контракту', 'Пример сериала с горизонтальным видео для проверки горизонтального режима.',
     'https://picsum.photos/seed/drama-4/540/760', 1, 3, 10, '{"Брак","Комедия"}', '{}', 4, 54000)
  returning id, sort_order
),
urls(idx, url) as (
  values
    (0, 'https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8'),
    (1, 'https://test-streams.mux.dev/tos_ismc/main.m3u8'),
    (2, 'https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8'),
    (3, 'https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8')
)
insert into public.episodes (drama_id, episode_number, video_url, cover_url, like_count)
select d.id, n, u.url, 'https://picsum.photos/seed/drama-' || d.sort_order || '-ep-' || n || '/540/960', (random() * 5000)::int
from d
cross join generate_series(1, 12) as n
join urls u on u.idx = (d.sort_order + n) % 4;
