\set ON_ERROR_STOP on
begin;
-- Fixtures remain inside this transaction and are never visible in admin/app.
create temporary table related_test_ids(name text primary key, id uuid default gen_random_uuid());
insert into related_test_ids(name) values
  ('source'), ('sibling'), ('best'), ('one-tag'), ('popular'), ('hidden'),
  ('empty'), ('adult'), ('season-one'), ('season-two');
insert into related_test_ids(name) select 'fallback-' || n from generate_series(1, 15) n;
insert into public.dramas(id, title, tags, is_published, age_rating, season_group, season_number, play_count)
select id, '[TEST related] ' || name,
  case when name in ('source','best','hidden','empty','adult','season-two') then array['Related_TEST_A','related_test_b']
       when name in ('one-tag','season-one') then array[' related_test_a ']
       else array[]::text[] end,
  name <> 'hidden', case when name = 'adult' then 18 else 16 end,
  case when name in ('source','sibling') then 'related-test-source-' || (select id from related_test_ids where name='source')
       when name in ('season-one','season-two') then 'related-test-other-' || (select id from related_test_ids where name='source') end,
  case when name in ('source','season-one') then 1 when name in ('sibling','season-two') then 2 end,
  case when name in ('popular','adult','season-two') then 1000000000 else 100 end
from related_test_ids;
insert into public.episodes(drama_id, episode_number, video_url)
select id, 1, 'https://example.test/related-fixture.mp4' from related_test_ids where name <> 'empty';
grant select on related_test_ids to anon, authenticated;

set local role anon;
do $$ begin
  begin perform public.get_related_dramas(gen_random_uuid());
    raise exception 'anon unexpectedly allowed';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role authenticated;
do $$
declare
  source_id uuid := (select id from related_test_ids where name='source');
  result jsonb;
  ids text[];
begin
  result := public.get_related_dramas(source_id, 100, false)::jsonb;
  select array_agg(e->>'drama_id' order by ord) into ids from jsonb_array_elements(result) with ordinality as r(e,ord);
  assert jsonb_array_length(result) = 12, 'limit must be bounded';
  assert ids[1] = (select id::text from related_test_ids where name='best'), 'shared tags rank before popularity';
  assert array_position(ids, (select id::text from related_test_ids where name='one-tag')) <
         array_position(ids, (select id::text from related_test_ids where name='popular')), 'one shared normalized tag outranks unrelated popular titles';
  assert ids @> array[(select id::text from related_test_ids where name='season-one')], 'recommend first season';
  assert not ids && array(select id::text from related_test_ids where name in ('source','sibling','hidden','empty','adult','season-two')),
    'exclude current franchise, drafts, empty titles, adult titles and duplicate seasons';
  assert not exists(select 1 from jsonb_array_elements(result) e where e ? 'play_url' or e ? 'video_url'), 'metadata must not expose video access';
  assert jsonb_array_length(public.get_related_dramas(source_id, 0)::jsonb) = 1;
  assert jsonb_array_length(public.get_related_dramas(source_id, null)::jsonb) = 6;
  assert public.get_related_dramas((select id from related_test_ids where name='hidden'))::jsonb = '[]'::jsonb;
  assert public.get_related_dramas(gen_random_uuid())::jsonb = '[]'::jsonb;
end $$;
reset role;

set local role authenticated;
do $$
declare result jsonb;
begin
  result := public.get_related_dramas((select id from related_test_ids where name='source'), 12, true)::jsonb;
  assert result->0->>'drama_id' = (select id::text from related_test_ids where name='adult'), 'explicit adult opt-in is honored';
end $$;
reset role;
rollback;
\echo PASS: related ranking, publication/age filters, franchise deduplication, bounded metadata and empty results; all fixtures rolled back.
