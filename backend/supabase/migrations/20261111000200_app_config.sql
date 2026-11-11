-- Server-side switches every app build reads at start and when it comes back
-- to the foreground (get_app_config). Edit them in app_settings, no app update:
--   app_min_build    {"ios":N,"android":N}  builds below N must update
--   app_latest_build {"ios":N,"android":N}  builds below N are offered the update
--   app_store_urls   {"ios":url,"android":url}  where «Обновить» leads
--   maintenance      {"enabled":bool,"message":text}  blocks every app screen
-- The values are public on purpose; nothing personal goes in or comes out.
insert into public.app_settings(key, value, description) values
  ('app_min_build', '{"ios":0,"android":0}',
   'Build thấp nhất còn dùng được (số sau dấu + trong pubspec). Thấp hơn: app bắt cập nhật'),
  ('app_latest_build', '{"ios":0,"android":0}',
   'Build mới nhất đã có trên store. Thấp hơn: app nhắc cập nhật, không bắt'),
  ('app_store_urls',
   '{"ios":"https://apps.apple.com/app/id6830851184","android":"https://play.google.com/store/apps/details?id=com.dramaru.app"}',
   'Link mở khi bấm «Обновить»'),
  ('maintenance', '{"enabled":false,"message":""}',
   'Bảo trì: enabled=true chặn mọi màn hình của app; message là chữ tiếng Nga (trống = câu mặc định)')
on conflict (key) do nothing;

create or replace function public.get_app_config(p_platform text default null,
  p_build integer default null)
returns json language plpgsql stable security definer set search_path = '' as $$
declare
  platform text := case when p_platform in ('ios', 'android') then p_platform end;
  min_build integer;
  latest_build integer;
  store_url text;
  maint jsonb;
begin
  if platform is not null then
    select (value->>platform)::integer into min_build
      from public.app_settings where key = 'app_min_build';
    select (value->>platform)::integer into latest_build
      from public.app_settings where key = 'app_latest_build';
    select value->>platform into store_url
      from public.app_settings where key = 'app_store_urls';
  end if;
  select value into maint from public.app_settings where key = 'maintenance';
  return json_build_object(
    'update', case
      when platform is null or p_build is null then 'none'
      when p_build < coalesce(min_build, 0) then 'required'
      when p_build < coalesce(latest_build, 0) then 'recommended'
      else 'none' end,
    'latest_build', latest_build,
    'store_url', case when store_url like 'https://%' then store_url end,
    'maintenance', coalesce((maint->>'enabled')::boolean, false),
    'message', nullif(left(btrim(coalesce(maint->>'message', '')), 500), ''));
end $$;
revoke all on function public.get_app_config(text, integer) from public;
grant execute on function public.get_app_config(text, integer) to anon, authenticated;
