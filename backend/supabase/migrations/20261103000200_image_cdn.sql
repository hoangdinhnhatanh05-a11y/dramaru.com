-- Public covers now use a dedicated HTTPS CDN. Only the application's cover
-- bucket is rewritten; unrelated image hosts and version query strings remain.
create or replace function public._cover_via_cdn(p_url text) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_url like 'https://storage.yandexcloud.net/dramaru-covers/%' then
      regexp_replace(p_url, '^https://storage\.yandexcloud\.net/dramaru-covers/',
        'https://images.dramaru.com/')
    when p_url like 'https://dramaru-covers.storage.yandexcloud.net/%' then
      regexp_replace(p_url, '^https://dramaru-covers\.storage\.yandexcloud\.net/',
        'https://images.dramaru.com/')
    else p_url end
$$;
revoke all on function public._cover_via_cdn(text) from public, anon, authenticated;

-- CSV imports and pasted origin links also use the CDN after being saved.
create or replace function public._route_cover_to_cdn() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.cover_url := public._cover_via_cdn(new.cover_url);
  return new;
end $$;
revoke all on function public._route_cover_to_cdn() from public, anon, authenticated;
create trigger cover_uses_cdn before insert or update of cover_url on public.dramas
  for each row execute function public._route_cover_to_cdn();
create trigger cover_uses_cdn before insert or update of cover_url on public.episodes
  for each row execute function public._route_cover_to_cdn();

update public.dramas
set cover_url = regexp_replace(cover_url,
  '^https://storage\.yandexcloud\.net/dramaru-covers/', 'https://images.dramaru.com/')
where cover_url like 'https://storage.yandexcloud.net/dramaru-covers/%';

update public.episodes
set cover_url = regexp_replace(cover_url,
  '^https://storage\.yandexcloud\.net/dramaru-covers/', 'https://images.dramaru.com/')
where cover_url like 'https://storage.yandexcloud.net/dramaru-covers/%';

update public.dramas
set cover_url = regexp_replace(cover_url,
  '^https://dramaru-covers\.storage\.yandexcloud\.net/', 'https://images.dramaru.com/')
where cover_url like 'https://dramaru-covers.storage.yandexcloud.net/%';

update public.episodes
set cover_url = regexp_replace(cover_url,
  '^https://dramaru-covers\.storage\.yandexcloud\.net/', 'https://images.dramaru.com/')
where cover_url like 'https://dramaru-covers.storage.yandexcloud.net/%';
