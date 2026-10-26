-- Nhật ký đồng ý (152-ФЗ): ai đồng ý gì, với phiên bản văn bản nào, khi nào, từ IP nào.
-- Web và app ghi qua record_consent(); không có policy ghi trực tiếp cho người dùng.
-- Khi xóa tài khoản, dòng nhật ký vẫn giữ làm bằng chứng (user_id thành null).

create table public.consents (
  id                bigint generated always as identity primary key,
  user_id           uuid references auth.users (id) on delete set null,
  consent_type      text not null check (consent_type in ('pd_processing', 'terms', 'marketing', 'cookies')),
  -- phiên bản văn bản người dùng thực sự thấy (web công bố ở /legal-versions.json); 'unknown' nếu app không tải được
  document_version  text not null check (document_version ~ '^[A-Za-z0-9._-]{1,64}$'),
  -- rút lại đồng ý = một dòng mới với granted = false
  granted           boolean not null default true,
  source            text not null check (source in ('web', 'ios', 'android')),
  ip                inet,
  user_agent        text,
  created_at        timestamptz not null default now()
);
create index consents_user_idx on public.consents (user_id, created_at desc);
alter table public.consents enable row level security;
create policy "xem nhật ký đồng ý của mình" on public.consents
  for select to authenticated using (user_id = (select auth.uid()));

-- IP thật của người dùng: Caddy ghi đè X-Forwarded-For bằng IP client, Kong nối thêm
-- hop của nó phía sau, nên lấy phần tử ĐẦU TIÊN; không đọc được thì để null.
create or replace function public._request_ip() returns inet
language plpgsql stable set search_path = '' as $$
declare
  v_headers json := nullif(current_setting('request.headers', true), '')::json;
  v_raw text;
begin
  v_raw := btrim(split_part(coalesce(v_headers ->> 'x-forwarded-for', ''), ',', 1));
  if v_raw = '' then
    v_raw := btrim(coalesce(v_headers ->> 'x-real-ip', ''));
  end if;
  return nullif(v_raw, '')::inet;
exception when others then
  return null;
end;
$$;
revoke execute on function public._request_ip() from public, anon, authenticated;

create or replace function public.record_consent(
  p_type text, p_version text, p_source text, p_granted boolean default true)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := auth.uid();
  v_headers json := nullif(current_setting('request.headers', true), '')::json;
  v_row public.consents;
begin
  if v_uid is null then raise exception 'NOT_AUTHENTICATED'; end if;
  if p_type is null or p_type not in ('pd_processing', 'terms', 'marketing', 'cookies') then
    raise exception 'BAD_CONSENT_TYPE';
  end if;
  if p_source is null or p_source not in ('web', 'ios', 'android') then
    raise exception 'BAD_SOURCE';
  end if;
  if p_version is null or p_version !~ '^[A-Za-z0-9._-]{1,64}$' then
    raise exception 'BAD_VERSION';
  end if;

  -- chống ghi rác: tối đa 20 dòng mỗi giờ cho mỗi người dùng (khóa theo user để hai
  -- lần gọi cùng lúc không cùng lọt qua bước đếm)
  perform pg_advisory_xact_lock(hashtextextended('consents:' || v_uid::text, 0));
  if (select count(*) from public.consents
       where user_id = v_uid and created_at > now() - interval '1 hour') >= 20 then
    raise exception 'TOO_MANY_REQUESTS';
  end if;

  insert into public.consents (user_id, consent_type, document_version, granted, source, ip, user_agent)
  values (v_uid, p_type, p_version, coalesce(p_granted, true), p_source,
          public._request_ip(), left(v_headers ->> 'user-agent', 500))
  returning * into v_row;

  return json_build_object('id', v_row.id, 'created_at', v_row.created_at);
end;
$$;

-- trạng thái mới nhất của từng loại đồng ý của người đang đăng nhập
create or replace function public.get_my_consents() returns json
language sql stable security definer set search_path = '' as $$
  select coalesce(json_agg(json_build_object(
           'consent_type', c.consent_type,
           'document_version', c.document_version,
           'granted', c.granted,
           'source', c.source,
           'created_at', c.created_at) order by c.consent_type), '[]'::json)
  from (select distinct on (consent_type) *
          from public.consents
         where user_id = auth.uid()
         order by consent_type, created_at desc, id desc) c
$$;

revoke execute on function public.record_consent(text, text, text, boolean) from public, anon;
revoke execute on function public.get_my_consents() from public, anon;
grant execute on function public.record_consent(text, text, text, boolean) to authenticated;
grant execute on function public.get_my_consents() to authenticated;
