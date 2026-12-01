-- Run as the project migration role against a test database or via MCP.
-- Fixtures and profile writes are rolled back.
begin;

do $$
declare
  user_a uuid := gen_random_uuid();
  user_b uuid := gen_random_uuid();
begin
  insert into auth.users (id) values (user_a), (user_b);
  perform set_config('profile_test.user_a', user_a::text, true);
  perform set_config('profile_test.user_b', user_b::text, true);

  if not (select relrowsecurity from pg_catalog.pg_class
    where oid = 'finance_private.profiles'::regclass) then
    raise exception 'Profile RLS is disabled';
  end if;
  if has_schema_privilege('anon', 'finance_private', 'USAGE')
    or has_function_privilege('anon', 'public.ensure_profile()', 'EXECUTE')
    or exists (
      select 1
      from pg_catalog.pg_proc p, lateral aclexplode(p.proacl) acl
      where p.oid = 'public.ensure_profile()'::regprocedure and acl.grantee = 0
    ) then
    raise exception 'Unexpected anonymous or PUBLIC access';
  end if;
end;
$$;

set local role authenticated;

do $$
declare
  user_a uuid := current_setting('profile_test.user_a')::uuid;
  user_b uuid := current_setting('profile_test.user_b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
begin
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  if public.ensure_profile() is distinct from user_a
    or public.ensure_profile() is distinct from user_a then
    raise exception 'Profile provisioning or retry failed for user A';
  end if;

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_b))::text, true);
  if public.ensure_profile() is distinct from user_b then
    raise exception 'Profile provisioning failed for user B';
  end if;
  if (select array_agg(user_id) from finance_private.profiles) is distinct from array[user_b] then
    raise exception 'User B cannot read only their own profile';
  end if;

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  if (select array_agg(user_id) from finance_private.profiles) is distinct from array[user_a] then
    raise exception 'User A can see another profile or has duplicate profiles';
  end if;
  begin
    insert into finance_private.profiles (user_id) values (user_b);
    raise exception 'Cross-owner insert unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    update finance_private.profiles set opening_date = current_date where user_id = user_b;
    if found then
      raise exception 'Cross-owner update unexpectedly succeeded';
    end if;
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claims',
    (claims || '{"app_metadata":{"provider":"email"}}'::jsonb || jsonb_build_object('sub', user_a))::text, true);
  if exists (select user_id from finance_private.profiles) then
    raise exception 'An email session can read a Google profile';
  end if;
  begin
    perform public.ensure_profile();
    raise exception 'An email session can provision a profile';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claims',
    (claims || '{"amr":[{"method":"password"}]}'::jsonb || jsonb_build_object('sub', user_a))::text, true);
  if exists (select user_id from finance_private.profiles) then
    raise exception 'A Google account signed in with a password can read profiles';
  end if;
  begin
    perform public.ensure_profile();
    raise exception 'A Google account signed in with a password can provision a profile';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);

do $$
begin
  begin
    perform public.ensure_profile();
    raise exception 'Anonymous provisioning unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform user_id from finance_private.profiles;
    raise exception 'Anonymous profile read unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;

rollback;
