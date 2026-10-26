-- Cửa hàng xu & VIP, điểm danh, lịch sử xem, tủ phim, tìm kiếm, xóa tài khoản.

create extension if not exists unaccent with schema extensions;

-- ---------------------------------------------------------------- cài đặt chung

-- Các con số kinh doanh, sửa trong trang quản trị (Table Editor), không cần cập nhật app.
create table public.app_settings (
  key          text primary key,
  value        jsonb not null,
  description  text
);
alter table public.app_settings enable row level security;

insert into public.app_settings (key, value, description) values
  ('signup_bonus_coins', '100', 'Số xu tặng khi người dùng mở app lần đầu'),
  ('checkin_rewards', '[10, 10, 15, 15, 20, 20, 40]', 'Xu điểm danh theo ngày liên tiếp, lặp lại mỗi 7 ngày'),
  ('bulk_discount', '0.6', 'Mở trọn bộ (hơn 3 tập) chỉ trả tỉ lệ này của giá gốc'),
  ('timezone', '"Asia/Ho_Chi_Minh"', 'Múi giờ tính ngày điểm danh');

create or replace function public._setting(p_key text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select value from public.app_settings where key = p_key
$$;
revoke execute on function public._setting(text) from public, anon, authenticated;

create or replace function public.signup_bonus_coins() returns int
language sql stable security definer set search_path = '' as $$
  select coalesce((public._setting('signup_bonus_coins') #>> '{}')::int, 0)
$$;

create or replace function public._bulk_price(p_price int, p_count int, p_remaining int) returns int
language sql stable security definer set search_path = '' as $$
  select case when p_count = p_remaining and p_remaining > 3
              then ceil(p_count * p_price
                        * coalesce((public._setting('bulk_discount') #>> '{}')::numeric, 1))::int
              else p_count * p_price end
$$;
revoke execute on function public._bulk_price(int, int, int) from public, anon, authenticated;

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
    'discount', coalesce((public._setting('bulk_discount') #>> '{}')::numeric, 1),
    'coins', coalesce((select coins from public.profiles where id = auth.uid()), 0),
    'is_vip', public._is_vip(auth.uid()));
end;
$$;

-- ---------------------------------------------------------------- cửa hàng

-- id phải trùng với mã sản phẩm tạo trên App Store Connect / Google Play Console
create table public.store_products (
  id               text primary key,
  kind             text not null check (kind in ('coins', 'vip')),
  title            text not null,
  description      text not null default '',
  coins            int not null default 0,
  bonus_coins      int not null default 0,
  -- số ngày VIP khi cửa hàng không trả ngày hết hạn (gói không tự gia hạn)
  vip_days         int not null default 0,
  is_subscription  boolean not null default false,
  -- giá hiển thị dự phòng; giá thật lấy từ App Store / Google Play theo quốc gia
  price_label      text,
  badge            text,
  sort_order       int not null default 0,
  is_active        boolean not null default true
);
alter table public.store_products enable row level security;
create policy "gói đang bán ai cũng xem được" on public.store_products
  for select to anon, authenticated using (is_active);

insert into public.store_products (id, kind, title, description, coins, bonus_coins, vip_days, is_subscription, price_label, badge, sort_order) values
  ('coins_100',  'coins', '100 xu',   '',                     100,    0,   0, false, '25.000 ₫',  null,        1),
  ('coins_300',  'coins', '300 xu',   'Tặng thêm 30 xu',      300,   30,   0, false, '69.000 ₫',  null,        2),
  ('coins_600',  'coins', '600 xu',   'Tặng thêm 90 xu',      600,   90,   0, false, '129.000 ₫', 'Phổ biến',  3),
  ('coins_1500', 'coins', '1500 xu',  'Tặng thêm 300 xu',    1500,  300,   0, false, '299.000 ₫', 'Lời nhất',  4),
  ('vip_week',   'vip',   'VIP tuần', 'Xem mọi tập không giới hạn trong 7 ngày',     0, 0,   7, true, '49.000 ₫',  null,        10),
  ('vip_month',  'vip',   'VIP tháng','Xem mọi tập không giới hạn trong 30 ngày',    0, 0,  30, true, '149.000 ₫', 'Tiết kiệm', 11),
  ('vip_year',   'vip',   'VIP năm',  'Xem mọi tập không giới hạn trong 365 ngày',   0, 0, 365, true, '990.000 ₫', 'Rẻ nhất',   12);

-- mỗi giao dịch của cửa hàng chỉ được cộng một lần (unique platform + transaction_id)
create table public.purchases (
  id                       bigint generated always as identity primary key,
  user_id                  uuid references auth.users (id) on delete set null,
  platform                 text not null check (platform in ('ios', 'android', 'dev')),
  product_id               text not null references public.store_products (id),
  transaction_id           text not null,
  original_transaction_id  text,
  expires_at               timestamptz,
  environment              text,
  raw                      jsonb,
  created_at               timestamptz not null default now(),
  unique (platform, transaction_id)
);
create index purchases_user_idx on public.purchases (user_id, created_at desc);
alter table public.purchases enable row level security;
create policy "xem giao dịch mua của mình" on public.purchases
  for select to authenticated using (user_id = (select auth.uid()));

-- Chỉ Edge Function iap-verify (service_role) gọi được, sau khi đã hỏi Apple/Google.
create or replace function public.grant_purchase(
  p_user uuid, p_platform text, p_product_id text, p_transaction_id text,
  p_original_transaction_id text default null, p_expires_at timestamptz default null,
  p_environment text default null, p_raw jsonb default null)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_product public.store_products;
  v_new boolean := false;
  v_total int;
begin
  select * into v_product from public.store_products where id = p_product_id;
  if not found then raise exception 'PRODUCT_NOT_FOUND'; end if;

  insert into public.purchases (user_id, platform, product_id, transaction_id,
                                original_transaction_id, expires_at, environment, raw)
  values (p_user, p_platform, p_product_id, p_transaction_id,
          p_original_transaction_id, p_expires_at, p_environment, p_raw)
  on conflict (platform, transaction_id) do nothing
  returning true into v_new;
  v_new := coalesce(v_new, false);

  if v_product.kind = 'coins' then
    if v_new then
      v_total := v_product.coins + v_product.bonus_coins;
      update public.profiles set coins = coins + v_total where id = p_user;
      insert into public.coin_transactions (user_id, amount, reason, ref)
      values (p_user, v_total, 'purchase', p_product_id);
    end if;
  elsif p_expires_at is not null then
    -- gói tự gia hạn: hạn VIP theo đúng ngày hết hạn cửa hàng trả về
    -- (cũng áp dụng khi khôi phục giao dịch trên tài khoản mới)
    update public.profiles set vip_until = greatest(coalesce(vip_until, p_expires_at), p_expires_at)
     where id = p_user;
  elsif v_new then
    update public.profiles
       set vip_until = greatest(coalesce(vip_until, now()), now()) + make_interval(days => v_product.vip_days)
     where id = p_user;
  end if;

  return (select json_build_object(
            'granted', v_new,
            'coins', coins,
            'vip_until', vip_until,
            'is_vip', coalesce(vip_until > now(), false))
          from public.profiles where id = p_user);
end;
$$;
revoke execute on function public.grant_purchase(uuid, text, text, text, text, timestamptz, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.grant_purchase(uuid, text, text, text, text, timestamptz, text, jsonb)
  to service_role;

-- gói VIP tự gia hạn gần nhất, để app nhờ server kiểm tra lại khi VIP vừa hết hạn
create or replace function public.get_my_subscription() returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object('platform', p.platform, 'product_id', p.product_id,
                           'original_transaction_id', p.original_transaction_id,
                           'transaction_id', p.transaction_id, 'expires_at', p.expires_at)
  from public.purchases p
  join public.store_products s on s.id = p.product_id
  where p.user_id = auth.uid() and s.kind = 'vip' and s.is_subscription
  order by p.expires_at desc nulls last limit 1
$$;

-- ---------------------------------------------------------------- điểm danh

create table public.daily_checkins (
  user_id     uuid not null references auth.users (id) on delete cascade,
  day         date not null,
  streak      int not null,
  coins       int not null,
  created_at  timestamptz not null default now(),
  primary key (user_id, day)
);
alter table public.daily_checkins enable row level security;
create policy "xem điểm danh của mình" on public.daily_checkins
  for select to authenticated using (user_id = (select auth.uid()));

create or replace function public._today() returns date
language sql stable security definer set search_path = '' as $$
  select (now() at time zone coalesce(public._setting('timezone') #>> '{}', 'Asia/Ho_Chi_Minh'))::date
$$;
revoke execute on function public._today() from public, anon, authenticated;

create or replace function public.get_checkin_status() returns json
language plpgsql stable security definer set search_path = '' as $$
declare
  v_today date := public._today();
  v_last public.daily_checkins;
  v_rewards jsonb := coalesce(public._setting('checkin_rewards'), '[10]'::jsonb);
  v_streak int := 0;
  v_claimed boolean := false;
begin
  select * into v_last from public.daily_checkins
   where user_id = auth.uid() order by day desc limit 1;
  if found then
    v_claimed := v_last.day = v_today;
    if v_last.day >= v_today - 1 then v_streak := v_last.streak; end if;
  end if;
  return json_build_object(
    'claimed_today', v_claimed,
    'streak', v_streak,
    'rewards', v_rewards,
    -- vị trí trong vòng 7 ngày của lần điểm danh tiếp theo
    'next_index', v_streak % jsonb_array_length(v_rewards),
    'next_reward', (v_rewards ->> (v_streak % jsonb_array_length(v_rewards)))::int);
end;
$$;

create or replace function public.claim_daily_checkin() returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_today date := public._today();
  v_last public.daily_checkins;
  v_rewards jsonb := coalesce(public._setting('checkin_rewards'), '[10]'::jsonb);
  v_streak int := 1;
  v_reward int;
  v_coins int;
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;
  select * into v_last from public.daily_checkins
   where user_id = v_uid order by day desc limit 1;
  if found and v_last.day = v_today then raise exception 'ALREADY_CLAIMED'; end if;
  if found and v_last.day = v_today - 1 then v_streak := v_last.streak + 1; end if;
  v_reward := (v_rewards ->> ((v_streak - 1) % jsonb_array_length(v_rewards)))::int;

  -- khóa chính (user_id, day) chặn việc nhận hai lần trong một ngày
  insert into public.daily_checkins (user_id, day, streak, coins) values (v_uid, v_today, v_streak, v_reward);
  update public.profiles set coins = coins + v_reward where id = v_uid returning coins into v_coins;
  insert into public.coin_transactions (user_id, amount, reason) values (v_uid, v_reward, 'checkin');
  return json_build_object('reward', v_reward, 'streak', v_streak, 'coins', v_coins);
end;
$$;

-- ---------------------------------------------------------------- lịch sử xem

create table public.watch_history (
  user_id           uuid not null references auth.users (id) on delete cascade,
  drama_id          uuid not null references public.dramas (id) on delete cascade,
  episode_number    int not null,
  position_seconds  int not null default 0,
  updated_at        timestamptz not null default now(),
  primary key (user_id, drama_id)
);
create index watch_history_recent_idx on public.watch_history (user_id, updated_at desc);
alter table public.watch_history enable row level security;
create policy "xem lịch sử của mình" on public.watch_history
  for select to authenticated using (user_id = (select auth.uid()));

create or replace function public.save_progress(p_drama_id uuid, p_episode_number int, p_position_seconds int)
returns void
language sql security definer set search_path = '' as $$
  insert into public.watch_history (user_id, drama_id, episode_number, position_seconds, updated_at)
  select auth.uid(), p_drama_id, p_episode_number, greatest(p_position_seconds, 0), now()
  where auth.uid() is not null
  on conflict (user_id, drama_id) do update
    set episode_number = excluded.episode_number,
        position_seconds = excluded.position_seconds,
        updated_at = now()
$$;

create or replace function public.get_drama_progress(p_drama_id uuid) returns json
language sql stable security definer set search_path = '' as $$
  select json_build_object('episode_number', episode_number, 'position_seconds', position_seconds)
  from public.watch_history where user_id = auth.uid() and drama_id = p_drama_id
$$;

create or replace function public.get_continue_watching() returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(json_build_object(
           'drama_meta', public._drama_meta(d),
           'episode_number', h.episode_number,
           'position_seconds', h.position_seconds) order by h.updated_at desc), '[]'::json)
  from public.watch_history h
  join public.dramas d on d.id = h.drama_id and d.is_published
  where h.user_id = auth.uid()
    and h.drama_id in (select drama_id from public.watch_history
                       where user_id = auth.uid() order by updated_at desc limit 20)
$$;

-- ---------------------------------------------------------------- tủ phim (yêu thích)

create table public.favorites (
  user_id     uuid not null references auth.users (id) on delete cascade,
  drama_id    uuid not null references public.dramas (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (user_id, drama_id)
);
alter table public.favorites enable row level security;
create policy "xem tủ phim của mình" on public.favorites
  for select to authenticated using (user_id = (select auth.uid()));

create or replace function public.toggle_favorite(p_drama_id uuid) returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;
  delete from public.favorites where user_id = v_uid and drama_id = p_drama_id;
  if found then
    return json_build_object('is_favorite', false);
  end if;
  insert into public.favorites (user_id, drama_id) values (v_uid, p_drama_id);
  return json_build_object('is_favorite', true);
end;
$$;

create or replace function public.is_favorite(p_drama_id uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.favorites where user_id = auth.uid() and drama_id = p_drama_id)
$$;

create or replace function public.get_my_list() returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(public._drama_meta(d) order by f.created_at desc), '[]'::json)
  from public.favorites f
  join public.dramas d on d.id = f.drama_id and d.is_published
  where f.user_id = auth.uid()
$$;

-- ---------------------------------------------------------------- tìm kiếm

-- không phân biệt hoa thường và dấu: "tong tai" tìm ra "Tổng tài"
create or replace function public.search_dramas(p_query text) returns json
language sql stable security definer set search_path = '' as $$
  with q as (select '%' || extensions.unaccent(lower(btrim(coalesce(p_query, '')))) || '%' as pattern)
  select coalesce(json_agg(public._drama_meta(d) order by d.play_count desc), '[]'::json)
  from public.dramas d, q
  where d.is_published
    and char_length(btrim(coalesce(p_query, ''))) > 0
    and (extensions.unaccent(lower(d.title)) like q.pattern
         or extensions.unaccent(lower(array_to_string(d.tags, ' '))) like q.pattern)
$$;

-- ---------------------------------------------------------------- tài khoản

-- App Store yêu cầu cho phép người dùng tự xóa tài khoản ngay trong app
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED'; end if;
  delete from auth.users where id = auth.uid();
end;
$$;

revoke execute on function public.claim_daily_checkin() from public, anon;
revoke execute on function public.save_progress(uuid, int, int) from public, anon;
revoke execute on function public.toggle_favorite(uuid) from public, anon;
revoke execute on function public.delete_my_account() from public, anon;
revoke execute on function public.get_my_subscription() from public, anon;
grant execute on function public.claim_daily_checkin() to authenticated;
grant execute on function public.save_progress(uuid, int, int) to authenticated;
grant execute on function public.toggle_favorite(uuid) to authenticated;
grant execute on function public.delete_my_account() to authenticated;
grant execute on function public.get_my_subscription() to authenticated;
