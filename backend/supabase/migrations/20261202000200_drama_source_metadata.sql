-- Metadata cấp phim từ pipeline (<nguồn>/<Tên_Phim>/metadata.json, khối "raw"): tên, mô tả,
-- thể loại tiếng Nga, poster, trạng thái duyệt. media-sync ghi qua media_sync_drama() mỗi khi
-- file metadata đổi (ETag khác), nên sửa tay trong /admin/ được giữ tới lần metadata đổi sau.
--
-- Phần không dành cho người xem (trang nguồn, book_id, is_ai, số tập ở nguồn...) nằm ở
-- drama_source_meta: chỉ server đọc được, không đi qua API công khai như cột của dramas.

create table public.drama_source_meta (
  drama_id uuid primary key references public.dramas(id) on delete cascade,
  -- ETag của metadata.json đã áp; media-sync bỏ qua phim có ETag không đổi
  etag text not null,
  -- link poster ở nguồn đã tải về (đổi link thì tải lại)
  cover_src text,
  -- trạng thái duyệt của pipeline lần trước ("ok", "rejected_subs"...)
  status text,
  meta jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.drama_source_meta enable row level security;
revoke all on public.drama_source_meta from anon, authenticated;

-- Phim đã có của một nguồn và metadata đã áp lần trước.
create or replace function public.media_sync_drama_state(p_source_prefix text)
returns table (source_key text, etag text, cover_src text, has_poster boolean)
language sql stable security definer set search_path = '' as $$
  select d.source_key, s.etag, s.cover_src, s.cover_src is not null and d.cover_url is not null
    from public.dramas d
    left join public.drama_source_meta s on s.drama_id = d.id
   where d.source_key like replace(replace(p_source_prefix, '_', '\_'), '%', '\%') || '%'
$$;

-- Áp metadata cho phim đã có (phim được tạo khi tập đầu tiên được đồng bộ). p:
--   source_key, etag (bắt buộc)
--   title, description: tiếng Nga; rỗng thì giữ giá trị cũ
--   tags: thể loại (text[]); rỗng thì giữ
--   poster_url, cover_src: poster đã đưa lên bucket ảnh và link gốc của nó
--   status: trạng thái duyệt. Khi đổi: "rejected..." thì ẩn phim, khác thì đăng lại.
--           Không đổi thì giữ is_published (ẩn/đăng tay trong /admin/ vẫn có hiệu lực).
--   meta: phần còn lại, lưu ở drama_source_meta
-- Trả id phim, null nếu chưa có phim với source_key đó.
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
    cover_url = coalesce(nullif(p->>'poster_url', ''), cover_url),
    is_published = case
      when v_status is null or v_status is not distinct from v_prev.status then is_published
      else v_status not like 'rejected%'
    end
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

revoke execute on function public.media_sync_drama_state(text) from public, anon, authenticated;
revoke execute on function public.media_sync_drama(jsonb) from public, anon, authenticated;
grant execute on function public.media_sync_drama_state(text) to service_role;
grant execute on function public.media_sync_drama(jsonb) to service_role;
