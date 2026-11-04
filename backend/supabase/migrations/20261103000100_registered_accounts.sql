-- Guests may browse and play free episodes. Account features require a verified
-- email, including requests from older app builds. No existing account is deleted.
create or replace function public._is_registered_user(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from auth.users where id=p_user
    and not is_anonymous and email_confirmed_at is not null
    and coalesce(email,'')<>'')
$$;
revoke all on function public._is_registered_user(uuid) from public, anon, authenticated;
grant execute on function public._is_registered_user(uuid) to authenticated;

create or replace function public._registered_data_only() returns trigger
language plpgsql security definer set search_path = '' as $$
declare owner uuid := (to_jsonb(new)->>tg_argv[0])::uuid;
begin
  if owner is not null and not public._is_registered_user(owner) then
    raise exception 'ACCOUNT_REQUIRED';
  end if;
  return new;
end $$;
revoke all on function public._registered_data_only() from public, anon, authenticated;

-- Table-level checks also protect SECURITY DEFINER RPCs and payment grants.
do $$
declare name text;
begin
  foreach name in array array['coin_transactions','daily_checkins','favorites',
    'watch_history','episode_views','feed_signals','user_genre_prefs','unlocks',
    'purchases','payment_orders','comments','web_push_subscriptions'] loop
    execute format('create trigger registered_account_only before insert or update on public.%I
      for each row execute function public._registered_data_only(''user_id'')', name);
    if name<>'comments' then
      execute format('create policy registered_account_read on public.%I as restrictive
        for select to authenticated using (public._is_registered_user(auth.uid()))', name);
    end if;
  end loop;
end $$;

create or replace function public._guest_profile_read_only() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not public._is_registered_user(new.id) then
    if tg_op='INSERT' then
      if new.coins<>0 or new.vip_until is not null then raise exception 'ACCOUNT_REQUIRED'; end if;
    elsif (new.coins,new.vip_until,new.display_name,new.reco_onboarded_at)
       is distinct from (old.coins,old.vip_until,old.display_name,old.reco_onboarded_at) then
      raise exception 'ACCOUNT_REQUIRED';
    end if;
  end if;
  return new;
end $$;
revoke all on function public._guest_profile_read_only() from public, anon, authenticated;
create trigger guest_profile_read_only before insert or update on public.profiles
  for each row execute function public._guest_profile_read_only();

create or replace function public._award_signup_bonus(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare bonus integer := public.signup_bonus_coins();
begin
  if not public._is_registered_user(p_user) then return; end if;
  perform 1 from public.profiles where id=p_user for update;
  if not found or exists(select 1 from public.coin_transactions
    where user_id=p_user and reason='signup_bonus') then return; end if;
  update public.profiles set coins=coins+bonus where id=p_user;
  insert into public.coin_transactions(user_id,amount,reason)
    values(p_user,bonus,'signup_bonus');
end $$;
revoke all on function public._award_signup_bonus(uuid) from public, anon, authenticated;

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles(id,display_name,coins)
    values(new.id,null,0);
  perform public._award_signup_bonus(new.id);
  return new;
end $$;

create or replace function public._on_email_verified() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform public._award_signup_bonus(new.id);
  return new;
end $$;
revoke all on function public._on_email_verified() from public, anon, authenticated;
create trigger registered_signup_bonus after update of email_confirmed_at,is_anonymous,email
  on auth.users for each row execute function public._on_email_verified();

create or replace function public.get_my_wallet() returns json
language sql stable security definer set search_path = '' as $$
  select case when public._is_registered_user(auth.uid()) then json_build_object(
    'coins',p.coins,'vip_until',p.vip_until,'is_vip',coalesce(p.vip_until>now(),false),
    'display_name',p.display_name)
    else json_build_object('coins',0,'vip_until',null,'is_vip',false,'display_name',null) end
  from public.profiles p where p.id=auth.uid()
$$;

create or replace function public._is_vip(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public._is_registered_user(p_user)
    and coalesce((select vip_until>now() from public.profiles where id=p_user),false)
$$;

-- The endpoint remains as an explicit refusal for old clients. Neither logout
-- nor withdrawing consent deletes an account. Only operators manage removal.
create or replace function public.delete_my_account() returns void
language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'ACCOUNT_DELETION_DISABLED';
end $$;
revoke all on function public.delete_my_account() from public, anon, authenticated;

update public.app_settings set description='Xu tặng một lần sau khi xác nhận email'
  where key='signup_bonus_coins';
