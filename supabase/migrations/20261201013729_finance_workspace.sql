create schema finance_private;

revoke all on schema finance_private from public, anon, authenticated;
alter default privileges in schema finance_private
  revoke all on tables from public, anon, authenticated;
alter default privileges revoke execute on functions from public;
alter default privileges in schema public
  revoke execute on functions from anon, authenticated;

create table finance_private.profiles (
  user_id uuid primary key references auth.users (id) on delete restrict,
  opening_date date,
  data_version bigint not null default 0 check (data_version >= 0)
);

alter table finance_private.profiles enable row level security;
revoke all on table finance_private.profiles from public, anon, authenticated;
grant usage on schema finance_private to authenticated;
grant select (user_id), insert (user_id) on finance_private.profiles to authenticated;

create policy profiles_select_own
  on finance_private.profiles for select to authenticated
  using (
    user_id = (select auth.uid())
    and (select auth.jwt() -> 'app_metadata' ->> 'provider') = 'google'
    and (select auth.jwt() ->> 'is_anonymous') = 'false'
  );

create policy profiles_insert_own
  on finance_private.profiles for insert to authenticated
  with check (
    user_id = (select auth.uid())
    and (select auth.jwt() -> 'app_metadata' ->> 'provider') = 'google'
    and (select auth.jwt() ->> 'is_anonymous') = 'false'
    and opening_date is null
    and data_version = 0
  );

create function public.ensure_profile()
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  owner_id uuid := auth.uid();
begin
  if owner_id is null then
    raise exception 'Authentication required' using errcode = '42501';
  end if;

  insert into finance_private.profiles (user_id)
  values (owner_id)
  on conflict (user_id) do nothing;

  return owner_id;
end;
$$;

revoke all on function public.ensure_profile() from public, anon, authenticated, service_role;
grant execute on function public.ensure_profile() to authenticated;
