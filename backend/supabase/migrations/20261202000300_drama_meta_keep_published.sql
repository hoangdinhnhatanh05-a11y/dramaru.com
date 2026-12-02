-- media_sync_drama() không còn ẩn/đăng phim theo "status" của metadata.
--
-- "rejected_subs" chỉ là kết quả bước subcheck của pipeline (khung phụ đề in sẵn trong video
-- nguồn cao hơn max_height). Processor vẫn che phụ đề đó, nên video lên app sạch: đó không
-- phải lý do để ẩn phim. Đăng/ẩn phim từ nay chỉ làm trong /admin/; status vẫn được lưu ở
-- drama_source_meta để tra cứu.

create or replace function public.media_sync_drama(p jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_drama uuid;
  v_prev public.drama_source_meta;
  v_status text := nullif(p->>'status', '');
  v_tags text[] := array(select btrim(t) from jsonb_array_elements_text(coalesce(p->'tags', '[]'::jsonb)) t
                         where btrim(t) <> '');
begin
  if coalesce(p->>'source_key', '') = '' or coalesce(p->>'etag', '') = '' then
    raise exception 'MEDIA_SYNC_BAD_PAYLOAD';
  end if;

  select id into v_drama from public.dramas where source_key = p->>'source_key' for update;
  if v_drama is null then
    return null;
  end if;
  select * into v_prev from public.drama_source_meta where drama_id = v_drama;

  update public.dramas set
    title = coalesce(nullif(btrim(p->>'title'), ''), title),
    description = coalesce(nullif(btrim(p->>'description'), ''), description),
    tags = case when cardinality(v_tags) > 0 then v_tags else tags end,
    cover_url = coalesce(nullif(p->>'poster_url', ''), cover_url)
  where id = v_drama;

  insert into public.drama_source_meta (drama_id, etag, cover_src, status, meta, updated_at)
  values (v_drama, p->>'etag',
          coalesce(nullif(p->>'cover_src', ''), v_prev.cover_src),
          coalesce(v_status, v_prev.status),
          coalesce(p->'meta', '{}'::jsonb), now())
  on conflict (drama_id) do update set
    etag = excluded.etag,
    cover_src = excluded.cover_src,
    status = excluded.status,
    meta = excluded.meta,
    updated_at = now();

  return v_drama;
end;
$$;

revoke execute on function public.media_sync_drama(jsonb) from public, anon, authenticated;
grant execute on function public.media_sync_drama(jsonb) to service_role;

-- Đăng lại các phim quy tắc cũ đã ẩn (status rejected_*). Quy tắc đó chỉ chạy một lần, ngày
-- 02.12.2026, ngay sau migration 20261202000200; trước đó các phim này đều đang được đăng.
update public.dramas d set is_published = true
  from public.drama_source_meta s
 where s.drama_id = d.id and s.status like 'rejected%' and not d.is_published;
