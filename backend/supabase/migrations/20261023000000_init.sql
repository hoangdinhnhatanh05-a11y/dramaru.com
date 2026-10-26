-- Phim ngắn AI: phim, tập, ví xu, VIP, mở khóa tập, bình luận.
-- Quy tắc tiền tệ: app không bao giờ tự cộng/trừ xu. Mọi thay đổi xu và mở khóa
-- đi qua các hàm SECURITY DEFINER bên dưới; bảng không có policy ghi cho người dùng.

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------- bảng

create table public.dramas (
  id             uuid primary key default gen_random_uuid(),
  title          text not null,
  description    text not null default '',
  cover_url      text,
  -- 0 = video dọc (kiểu DramaBox), 1 = video ngang
  orientation    smallint not null default 0 check (orientation in (0, 1)),
  -- số tập đầu được xem miễn phí
  free_episodes  int not null default 5 check (free_episodes >= 0),
  -- giá mở một tập, tính bằng xu
  episode_price  int not null default 10 check (episode_price >= 0),
  tags           text[] not null default '{}',
  -- vị trí hiển thị trên trang chủ: 'banner' = băng chuyền đầu trang
  sections       text[] not null default '{}',
  is_published   boolean not null default true,
  sort_order     int not null default 0,
  play_count     bigint not null default 0,
  created_at     timestamptz not null default now()
);

create table public.episodes (
  id                uuid primary key default gen_random_uuid(),
  drama_id          uuid not null references public.dramas (id) on delete cascade,
  episode_number    int not null check (episode_number >= 1),
  title             text,
  -- link phát trực tiếp: .m3u8 (HLS) hoặc .mp4
  video_url         text not null,
  cover_url         text,
  duration_seconds  numeric,
  -- để trống thì lấy theo hướng của phim (dọc 1080x1920, ngang 1920x1080)
  width             int,
  height            int,
  play_count        bigint not null default 0,
  like_count        bigint not null default 0,
  comment_count     bigint not null default 0,
  created_at        timestamptz not null default now(),
  unique (drama_id, episode_number)
);
create index episodes_drama_idx on public.episodes (drama_id, episode_number);

create table public.profiles (
  id            uuid primary key references auth.users (id) on delete cascade,
  display_name  text,
  coins         int not null default 0 check (coins >= 0),
  vip_until     timestamptz,
  created_at    timestamptz not null default now()
);

create table public.unlocks (
  user_id     uuid not null references auth.users (id) on delete cascade,
  episode_id  uuid not null references public.episodes (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (user_id, episode_id)
);

-- sổ cái xu: amount dương = cộng, âm = trừ
create table public.coin_transactions (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references auth.users (id) on delete cascade,
  amount      int not null,
  reason      text not null,
  ref         text,
  created_at  timestamptz not null default now()
);
create index coin_transactions_user_idx on public.coin_transactions (user_id, created_at desc);

create table public.comments (
  id            bigint generated always as identity primary key,
  episode_id    uuid not null references public.episodes (id) on delete cascade,
  user_id       uuid not null references auth.users (id) on delete cascade,
  display_name  text not null,
  content       text not null check (char_length(content) between 1 and 500),
  created_at    timestamptz not null default now()
);
create index comments_episode_idx on public.comments (episode_id, created_at desc);

-- ---------------------------------------------------------------- RLS

alter table public.dramas enable row level security;
alter table public.episodes enable row level security;
alter table public.profiles enable row level security;
alter table public.unlocks enable row level security;
alter table public.coin_transactions enable row level security;
alter table public.comments enable row level security;

create policy "phim đã đăng ai cũng xem được" on public.dramas
  for select to anon, authenticated using (is_published);

-- episodes: không có policy SELECT, vì video_url của tập bị khóa không được lộ ra.
-- App chỉ đọc tập qua get_drama_list().

create policy "xem hồ sơ của mình" on public.profiles
  for select to authenticated using (id = (select auth.uid()));

create policy "xem các tập mình đã mở" on public.unlocks
  for select to authenticated using (user_id = (select auth.uid()));

create policy "xem lịch sử xu của mình" on public.coin_transactions
  for select to authenticated using (user_id = (select auth.uid()));

create policy "bình luận ai cũng đọc được" on public.comments
  for select to anon, authenticated using (true);

-- ---------------------------------------------------------------- người dùng mới

-- số xu tặng khi người dùng mở app lần đầu
create or replace function public.signup_bonus_coins() returns int
language sql immutable as $$ select 100 $$;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name, coins)
  values (new.id, 'Khán giả ' || upper(substr(replace(new.id::text, '-', ''), 1, 6)),
          public.signup_bonus_coins());
  insert into public.coin_transactions (user_id, amount, reason)
  values (new.id, public.signup_bonus_coins(), 'signup_bonus');
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------- hàm nội bộ

create or replace function public._is_vip(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select vip_until > now() from public.profiles where id = p_user), false)
$$;

-- thông tin phim theo đúng định dạng app đang dùng (DramaMeta)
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
    'tags', d.tags
  )
$$;

-- thông tin tập theo định dạng VideoMeta; play_url = null nếu tập đang khóa
create or replace function public._video_meta(e public.episodes, d public.dramas, p_unlocked boolean)
returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'vid', e.id,
    'drama_id', d.id,
    'order', e.episode_number,
    'vip', not p_unlocked,
    'play_url', case when p_unlocked then e.video_url end,
    'caption', coalesce(e.title, d.title || ' - Tập ' || e.episode_number),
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

revoke execute on function public._is_vip(uuid) from public, anon, authenticated;
revoke execute on function public._drama_meta(public.dramas) from public, anon, authenticated;
revoke execute on function public._video_meta(public.episodes, public.dramas, boolean) from public, anon, authenticated;

-- ---------------------------------------------------------------- API cho app

-- trang chủ: băng chuyền, thịnh hành, mới ra, đề xuất
create or replace function public.get_drama_channel() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'loop', coalesce((
      select json_agg(public._drama_meta(d) order by d.sort_order, d.created_at desc)
      from public.dramas d
      where d.id in (select id from public.dramas
                     where is_published and 'banner' = any (sections)
                     order by sort_order, created_at desc, id limit 8)), '[]'::json),
    'trending', coalesce((
      select json_agg(public._drama_meta(d) order by d.play_count desc, d.id)
      from public.dramas d
      where d.id in (select id from public.dramas where is_published
                     order by play_count desc, id limit 10)), '[]'::json),
    'new', coalesce((
      select json_agg(public._drama_meta(d) order by d.created_at desc, d.id)
      from public.dramas d
      where d.id in (select id from public.dramas where is_published
                     order by created_at desc, id limit 10)), '[]'::json),
    'recommend', coalesce((
      select json_agg(public._drama_meta(d) order by d.sort_order, d.created_at desc, d.id)
      from public.dramas d
      where d.id in (select id from public.dramas where is_published
                     order by sort_order, created_at desc, id limit 60)), '[]'::json)
  )
$$;

-- tab "Đề xuất" lướt dọc: tập 1 của mỗi phim có tập miễn phí
create or replace function public.get_drama_feed(p_offset int default 0, p_page_size int default 10)
returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(json_build_object(
           'drama_meta', public._drama_meta(d),
           'video_meta', public._video_meta(e, d, true))
         order by d.sort_order, d.created_at desc, d.id), '[]'::json)
  from public.dramas d
  join public.episodes e on e.drama_id = d.id and e.episode_number = 1
  where d.id in (select id from public.dramas
                 where is_published and free_episodes >= 1
                 order by sort_order, created_at desc, id
                 offset greatest(p_offset, 0) limit least(greatest(p_page_size, 1), 50))
$$;

-- danh sách tập của một phim, kèm trạng thái khóa theo người đang xem
create or replace function public.get_drama_list(p_drama_id uuid) returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(public._video_meta(
           e, d,
           e.episode_number <= d.free_episodes
             or public._is_vip(auth.uid())
             or exists (select 1 from public.unlocks u
                        where u.user_id = auth.uid() and u.episode_id = e.id))
         order by e.episode_number), '[]'::json)
  from public.dramas d
  join public.episodes e on e.drama_id = d.id
  where d.id = p_drama_id and d.is_published
$$;

-- ví của người đang đăng nhập
create or replace function public.get_my_wallet() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object(
    'coins', p.coins,
    'vip_until', p.vip_until,
    'is_vip', coalesce(p.vip_until > now(), false),
    'display_name', p.display_name)
  from public.profiles p where p.id = auth.uid()
$$;

-- báo giá mở khóa: app chỉ hiển thị, server tự tính lại khi trừ xu
create or replace function public.get_unlock_quote(p_drama_id uuid) returns json
language plpgsql stable security definer set search_path = '' as $$
declare
  v_drama public.dramas;
  v_locked int;
begin
  select * into v_drama from public.dramas where id = p_drama_id and is_published;
  if not found then raise exception 'DRAMA_NOT_FOUND'; end if;
  select count(*) into v_locked from public.episodes e
   where e.drama_id = p_drama_id and e.episode_number > v_drama.free_episodes
     and not exists (select 1 from public.unlocks u where u.user_id = auth.uid() and u.episode_id = e.id);
  return json_build_object(
    'episode_price', v_drama.episode_price,
    'locked_count', v_locked,
    'all_price', public._bulk_price(v_drama.episode_price, v_locked, v_locked),
    'discount', 0.6,
    'coins', coalesce((select coins from public.profiles where id = auth.uid()), 0),
    'is_vip', public._is_vip(auth.uid()));
end;
$$;

-- mở cả bộ (hơn 3 tập) được giảm còn 60% giá
create or replace function public._bulk_price(p_price int, p_count int, p_remaining int) returns int
language sql immutable as $$
  select case when p_count = p_remaining and p_remaining > 3
              then ceil(p_count * p_price * 0.6)::int
              else p_count * p_price end
$$;

-- trừ xu và mở khóa các tập
create or replace function public.unlock_episodes(p_drama_id uuid, p_episode_ids uuid[]) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_drama public.dramas;
  v_coins int;
  v_targets uuid[];
  v_remaining int;
  v_cost int;
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;

  -- khóa dòng ví để hai lần bấm cùng lúc không bị trừ xu hai lần
  select coins into v_coins from public.profiles where id = v_uid for update;
  if not found then raise exception 'PROFILE_NOT_FOUND'; end if;

  select * into v_drama from public.dramas where id = p_drama_id and is_published;
  if not found then raise exception 'DRAMA_NOT_FOUND'; end if;

  if public._is_vip(v_uid) then
    return json_build_object('coins', v_coins, 'spent', 0, 'unlocked', '[]'::json);
  end if;

  select array_agg(e.id) into v_targets from public.episodes e
   where e.drama_id = p_drama_id and e.id = any (p_episode_ids)
     and e.episode_number > v_drama.free_episodes
     and not exists (select 1 from public.unlocks u where u.user_id = v_uid and u.episode_id = e.id);

  if v_targets is null then
    return json_build_object('coins', v_coins, 'spent', 0, 'unlocked', '[]'::json);
  end if;

  select count(*) into v_remaining from public.episodes e
   where e.drama_id = p_drama_id and e.episode_number > v_drama.free_episodes
     and not exists (select 1 from public.unlocks u where u.user_id = v_uid and u.episode_id = e.id);

  v_cost := public._bulk_price(v_drama.episode_price, cardinality(v_targets), v_remaining);
  if v_coins < v_cost then
    raise exception 'INSUFFICIENT_COINS' using detail = json_build_object('need', v_cost, 'have', v_coins)::text;
  end if;

  update public.profiles set coins = coins - v_cost where id = v_uid returning coins into v_coins;
  insert into public.unlocks (user_id, episode_id) select v_uid, unnest(v_targets) on conflict do nothing;
  insert into public.coin_transactions (user_id, amount, reason, ref)
  values (v_uid, -v_cost, 'unlock', p_drama_id::text);

  return json_build_object('coins', v_coins, 'spent', v_cost, 'unlocked', to_json(v_targets));
end;
$$;

-- bình luận của một tập
create or replace function public.get_video_comments(p_episode_id uuid) returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(json_build_object(
           'content', c.content,
           'name', c.display_name,
           'createTime', c.created_at,
           'like', 0) order by c.created_at desc), '[]'::json)
  from (select * from public.comments where episode_id = p_episode_id
        order by created_at desc limit 200) c
$$;

create or replace function public.add_comment(p_episode_id uuid, p_content text) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_name text;
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;
  select display_name into v_name from public.profiles where id = v_uid;
  insert into public.comments (episode_id, user_id, display_name, content)
  values (p_episode_id, v_uid, coalesce(v_name, 'Khán giả'), btrim(p_content));
  update public.episodes set comment_count = comment_count + 1 where id = p_episode_id;
  return json_build_object('ok', true);
end;
$$;

-- đếm lượt xem (gọi khi một tập bắt đầu phát)
create or replace function public.record_play(p_episode_id uuid) returns void
language sql security definer set search_path = '' as $$
  update public.episodes set play_count = play_count + 1 where id = p_episode_id;
  update public.dramas set play_count = play_count + 1
   where id = (select drama_id from public.episodes where id = p_episode_id);
$$;

revoke execute on function public._bulk_price(int, int, int) from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.unlock_episodes(uuid, uuid[]) from public, anon;
revoke execute on function public.add_comment(uuid, text) from public, anon;
revoke execute on function public.get_my_wallet() from public, anon;
grant execute on function public.unlock_episodes(uuid, uuid[]) to authenticated;
grant execute on function public.add_comment(uuid, text) to authenticated;
grant execute on function public.get_my_wallet() to authenticated;
