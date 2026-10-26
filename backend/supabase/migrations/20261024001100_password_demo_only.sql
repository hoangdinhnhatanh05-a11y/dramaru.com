-- Mật khẩu chỉ dành cho tài khoản demo của người duyệt App Store (app_metadata.demo_account = true,
-- backend/scripts/create-demo-account.mjs). Mọi người khác đăng nhập bằng mã 6 số gửi qua email.
--
-- Lý do: Auth không tắt riêng được đăng ký email + mật khẩu (POST /auth/v1/signup) khi vẫn cho đăng
-- nhập bằng mã email. Kẻ xấu đăng ký trước email của nạn nhân kèm mật khẩu của hắn (tài khoản chưa
-- xác nhận); sau này nạn nhân «lưu tài khoản» bằng email đó, nhận mã và xác nhận email; mật khẩu của
-- kẻ xấu vẫn còn trong tài khoản, nên hắn đăng nhập được vào cùng tài khoản (VIP, xu, lịch sử,
-- xóa tài khoản...). Trigger dưới đây xóa mọi mật khẩu của tài khoản không phải demo ngay khi nó
-- được ghi, nên /token?grant_type=password luôn bị từ chối với các tài khoản đó.
-- (Auth tự sinh một mật khẩu ngẫu nhiên khi tạo người dùng mới bằng mã email; không ai biết mật
-- khẩu đó, nên xóa nó không ảnh hưởng gì.)
--
-- Tạo tài khoản demo: tạo người dùng kèm app_metadata trước, đặt mật khẩu bằng một lệnh cập nhật
-- riêng sau đó (script và test làm đúng như vậy), vì Auth có thể ghi app_metadata sau mật khẩu.

create or replace function public._only_demo_passwords() returns trigger
language plpgsql set search_path = '' as $$
begin
  if coalesce(new.encrypted_password, '') <> ''
     and coalesce(new.raw_app_meta_data ->> 'demo_account', '') <> 'true' then
    new.encrypted_password := '';
  end if;
  return new;
end;
$$;
revoke execute on function public._only_demo_passwords() from public, anon, authenticated;

-- cả khi bỏ cờ demo_account khỏi một tài khoản: mật khẩu của nó bị xóa luôn
create trigger only_demo_passwords
  before insert or update of encrypted_password, raw_app_meta_data on auth.users
  for each row execute function public._only_demo_passwords();

-- mật khẩu đã có từ trước của các tài khoản không phải demo
update auth.users set encrypted_password = ''
 where coalesce(encrypted_password, '') <> ''
   and coalesce(raw_app_meta_data ->> 'demo_account', '') <> 'true';
