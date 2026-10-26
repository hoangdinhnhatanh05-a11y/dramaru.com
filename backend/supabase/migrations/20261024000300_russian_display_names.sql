-- Tên hiển thị mặc định tiếng Nga cho người xem ở Nga: "Зритель XXXXXX" thay cho "Khán giả XXXXXX".

-- ---------------------------------------------------------------- tên mặc định

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, display_name, coins)
  values (new.id, 'Зритель ' || upper(substr(replace(new.id::text, '-', ''), 1, 6)),
          public.signup_bonus_coins());
  insert into public.coin_transactions (user_id, amount, reason)
  values (new.id, public.signup_bonus_coins(), 'signup_bonus');
  return new;
end;
$$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- đổi tên mặc định cũ (app chưa cho tự đặt tên nên chỉ có tên tự sinh)
update public.profiles
   set display_name = 'Зритель ' || right(display_name, 6)
 where display_name ~ '^Khán giả [0-9A-F]{6}$';
update public.comments
   set display_name = 'Зритель ' || right(display_name, 6)
 where display_name ~ '^Khán giả [0-9A-F]{6}$';
