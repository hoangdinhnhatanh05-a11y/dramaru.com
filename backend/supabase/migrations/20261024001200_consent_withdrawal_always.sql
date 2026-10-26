-- Rút lại đồng ý (granted = false) không bao giờ bị từ chối vì giới hạn tần suất (152-ФЗ điều 9
-- khoản 2: người dùng rút lại đồng ý bất cứ lúc nào; 38-ФЗ: hủy nhận tin quảng cáo có hiệu lực ngay).
-- Trước đây mọi dòng, kể cả rút lại, cùng chung giới hạn 20 dòng/giờ: bật/tắt công tắc nhận tin
-- 20 lần thì lần rút lại đồng ý xử lý dữ liệu cá nhân tiếp theo bị TOO_MANY_REQUESTS.
--   - đồng ý (granted = true): vẫn tối đa 20 dòng mỗi giờ cho mỗi người dùng, chỉ đếm dòng đồng ý;
--   - rút lại: luôn được nhận. Nếu dòng mới nhất cùng loại đã là rút lại thì không ghi thêm dòng
--     (không có gì thay đổi) và trả về dòng đó, nên rút lại cũng không làm đầy nhật ký được: số dòng
--     rút lại mỗi giờ không vượt quá số dòng đồng ý + số loại đồng ý.

create or replace function public.record_consent(
  p_type text, p_version text, p_source text, p_granted boolean default true)
returns json
language plpgsql security definer set search_path = '' as $$
declare
  v_uid uuid := public._require_user();
  v_headers json := nullif(current_setting('request.headers', true), '')::json;
  v_granted boolean := coalesce(p_granted, true);
  v_last public.consents;
  v_row public.consents;
begin
  if p_type is null or p_type not in ('pd_processing', 'terms', 'marketing', 'cookies') then
    raise exception 'BAD_CONSENT_TYPE';
  end if;
  if p_source is null or p_source not in ('web', 'ios', 'android') then
    raise exception 'BAD_SOURCE';
  end if;
  if p_version is null or p_version !~ '^[A-Za-z0-9._-]{1,64}$' then
    raise exception 'BAD_VERSION';
  end if;

  -- khóa theo user để hai lần gọi cùng lúc không cùng lọt qua bước đếm / kiểm tra
  perform pg_advisory_xact_lock(hashtextextended('consents:' || v_uid::text, 0));
  if v_granted then
    if (select count(*) from public.consents
         where user_id = v_uid and granted
           and created_at > now() - interval '1 hour') >= 20 then
      raise exception 'TOO_MANY_REQUESTS';
    end if;
  else
    select * into v_last from public.consents
     where user_id = v_uid and consent_type = p_type
     order by created_at desc, id desc
     limit 1;
    if found and not v_last.granted then
      return json_build_object('id', v_last.id, 'created_at', v_last.created_at);
    end if;
  end if;

  insert into public.consents (user_id, consent_type, document_version, granted, source, ip, user_agent)
  values (v_uid, p_type, p_version, v_granted, p_source,
          public._request_ip(), left(v_headers ->> 'user-agent', 500))
  returning * into v_row;

  return json_build_object('id', v_row.id, 'created_at', v_row.created_at);
end;
$$;

revoke execute on function public.record_consent(text, text, text, boolean) from public, anon;
grant execute on function public.record_consent(text, text, text, boolean) to authenticated;
