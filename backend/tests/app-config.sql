-- get_app_config: forced / offered updates and maintenance.
-- Run on the LOCAL database inside BEGIN/ROLLBACK:
--   docker exec -i supabase_db_phim-ngan-ai psql -U postgres -v ON_ERROR_STOP=1 \
--     -c 'begin' -f - -c 'rollback' < tests/app-config.sql
create or replace function pg_temp.assert_true(ok boolean,label text) returns void
language plpgsql as $$ begin
  if ok is distinct from true then raise exception 'FAIL: %',label; end if;
end $$;
do $$
declare c json;
begin
  perform pg_temp.assert_true(has_function_privilege('anon','public.get_app_config(text,integer)','EXECUTE'),'anon may read the config before consent');
  perform pg_temp.assert_true(not has_table_privilege('anon','public.app_settings','SELECT')
    or not exists(select 1 from pg_policy where polrelid='public.app_settings'::regclass and polpermissive),'app_settings itself stays closed');

  -- defaults: nothing forced, nothing offered, no maintenance
  c:=public.get_app_config('ios',8);
  perform pg_temp.assert_true(c->>'update'='none' and not (c->>'maintenance')::bool,'defaults are inert');
  perform pg_temp.assert_true(c->>'store_url' like 'https://apps.apple.com/%','iOS store link');
  perform pg_temp.assert_true(public.get_app_config('android',8)->>'store_url' like 'https://play.google.com/%','Android store link');

  update public.app_settings set value='{"ios":9,"android":5}' where key='app_min_build';
  update public.app_settings set value='{"ios":12,"android":10}' where key='app_latest_build';
  perform pg_temp.assert_true(public.get_app_config('ios',8)->>'update'='required','iOS below minimum must update');
  perform pg_temp.assert_true(public.get_app_config('ios',9)->>'update'='recommended','iOS at minimum is offered the update');
  perform pg_temp.assert_true(public.get_app_config('ios',12)->>'update'='none','iOS latest is fine');
  perform pg_temp.assert_true(public.get_app_config('android',8)->>'update'='recommended','platforms are independent');
  perform pg_temp.assert_true((public.get_app_config('ios',9)->>'latest_build')::int=12,'latest build returned');
  perform pg_temp.assert_true(public.get_app_config('ios',null)->>'update'='none','unknown build is never blocked');
  perform pg_temp.assert_true(public.get_app_config('web',1)->>'update'='none','unknown platform is never blocked');
  perform pg_temp.assert_true(public.get_app_config(null,1)->>'store_url' is null,'no store link without a platform');

  update public.app_settings set value='{"ios":"javascript:alert(1)","android":"http://example.invalid"}' where key='app_store_urls';
  perform pg_temp.assert_true(public.get_app_config('ios',8)->>'store_url' is null,'only https store links are returned');
  perform pg_temp.assert_true(public.get_app_config('android',8)->>'store_url' is null,'plain http store links are dropped');

  update public.app_settings set value=jsonb_build_object('enabled',true,'message','  '||repeat('я',600)||'  ') where key='maintenance';
  c:=public.get_app_config(null,null);
  perform pg_temp.assert_true((c->>'maintenance')::bool,'maintenance applies to every client');
  perform pg_temp.assert_true(char_length(c->>'message')=500,'message trimmed and capped');
  update public.app_settings set value='{"enabled":true,"message":""}' where key='maintenance';
  perform pg_temp.assert_true(public.get_app_config('ios',12)->>'message' is null,'empty message means the default text');
  raise notice 'PASS: app config updates, store links and maintenance';
end $$;
