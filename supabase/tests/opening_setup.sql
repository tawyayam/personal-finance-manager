-- Run as the migration role. The test users and their opening positions roll back.
begin;

do $$
declare
  user_a uuid := gen_random_uuid();
  user_b uuid := gen_random_uuid();
  relation regclass;
  routine regprocedure;
begin
  insert into auth.users (id) values (user_a), (user_b);
  perform set_config('setup_test.user_a', user_a::text, true);
  perform set_config('setup_test.user_b', user_b::text, true);

  foreach relation in array array[
    'finance_private.profiles'::regclass, 'finance_private.financial_accounts'::regclass,
    'finance_private.categories'::regclass, 'finance_private.obligations'::regclass, 'finance_private.savings_goals'::regclass
  ] loop
    if not (select relrowsecurity from pg_catalog.pg_class where oid = relation)
      or has_any_column_privilege('anon', relation, 'SELECT, INSERT, UPDATE')
      or has_table_privilege('anon', relation, 'DELETE') then
      raise exception 'Unexpected privileges or missing RLS on %', relation;
    end if;
  end loop;
  foreach routine in array array[
    'public.get_workspace_setup(boolean)'::regprocedure, 'public.finalize_workspace_setup(jsonb,text)'::regprocedure
  ] loop
    if not has_function_privilege('authenticated', routine, 'EXECUTE')
      or has_function_privilege('anon', routine, 'EXECUTE')
      or exists (select 1 from pg_catalog.pg_proc p, lateral aclexplode(p.proacl) acl
        where p.oid = routine and acl.grantee = 0)
      or (select prosecdef from pg_catalog.pg_proc where oid = routine) then
      raise exception 'Unexpected RPC grants or security mode on %', routine;
    end if;
  end loop;
end;
$$;

set local role authenticated;
do $$
declare
  user_a uuid := current_setting('setup_test.user_a')::uuid;
  user_b uuid := current_setting('setup_test.user_b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  example jsonb := '{
    "opening_date":"2026-12-01",
    "accounts":[
      {"name":"Bank Nizwa","account_type":"bank","amount_baisa":"800000"},
      {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"},
      {"name":"Cash","account_type":"cash","amount_baisa":"200000"}
    ],
    "obligations":[
      {"kind":"receivable","counterparty":"Same person","amount_baisa":"150000","original_amount_baisa":"200000","original_on":"2026-01-01"},
      {"kind":"entrusted","counterparty":"Same person","amount_baisa":"200000","account_index":1},
      {"kind":"payable","counterparty":"Same person","amount_baisa":"100000"}
    ],
    "savings":[{"name":"Emergency","amount_baisa":"100000","target_baisa":"500000","target_on":"2027-05-01"}]
  }';
  invalid_payload jsonb;
  result_a jsonb;
  result_b jsonb;
  user_b_account uuid;
begin
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  perform public.ensure_profile();
  if public.get_workspace_setup() is distinct from '{"opening_date":null,"data_version":"0"}'::jsonb then
    raise exception 'Wrong unfinished status';
  end if;

  begin
    perform public.finalize_workspace_setup(example, '1');
    raise exception 'Stale version was accepted';
  exception when sqlstate 'PT409' then null;
  end;

  foreach invalid_payload in array array[
    jsonb_set(example, '{opening_date}', '"2026-02-30"'),
    jsonb_set(example, '{accounts,0,amount_baisa}', '"-1"'),
    jsonb_set(example, '{accounts,0,amount_baisa}', '"1.0001"'),
    jsonb_set(example, '{accounts,0,amount_baisa}', '"9223372036854775808"'),
    jsonb_set(example, '{accounts,0,amount_baisa}', '800000'),
    jsonb_set(example, '{accounts,0,name}', '"Wrong bank"'),
    jsonb_set(example, '{accounts,2,name}', to_jsonb(U&'\0009\00A0\FEFF'::text)),
    jsonb_set(example, '{obligations,1,account_index}', '4'),
    jsonb_set(example, '{obligations,1,account_index}', '"e3725f10-a7af-49e3-a556-e8588dbfbe9e"'),
    jsonb_set(example, '{obligations,0,original_on}', '"2026-12-02"'),
    jsonb_set(example, '{obligations,0,original_amount_baisa}', '"149999"'),
    jsonb_set(example, '{savings,0,target_baisa}', '"0"')
  ] loop
    begin
      perform public.finalize_workspace_setup(invalid_payload, '0');
      raise exception 'Invalid payload was accepted';
    exception when data_exception then null;
    end;
  end loop;

  begin
    perform public.finalize_workspace_setup(jsonb_set(example, '{savings,0,amount_baisa}', '"700001"'), '0');
    raise exception 'One baisa over the limit was accepted';
  exception when sqlstate 'PT422' then null;
  end;

  if public.get_workspace_setup() is distinct from '{"opening_date":null,"data_version":"0"}'::jsonb
    or exists (select id from finance_private.financial_accounts)
    or exists (select name from finance_private.categories)
    or exists (select id from finance_private.obligations)
    or exists (select id from finance_private.savings_goals) then
    raise exception 'A failed setup left opening data behind';
  end if;

  result_a := public.finalize_workspace_setup(example, '0');
  if result_a -> 'totals' is distinct from '{
    "cash":"1000000","receivables":"150000","entrusted":"200000","payables":"100000",
    "allocated":"100000","assets":"1150000","net":"850000","available":"600000"
  }'::jsonb
    or result_a ->> 'data_version' is distinct from '1'
    or jsonb_array_length(result_a -> 'categories') is distinct from 9
    or jsonb_array_length(result_a -> 'accounts') is distinct from 3
    or jsonb_array_length(result_a -> 'obligations') is distinct from 3
    or jsonb_array_length(result_a -> 'savings') is distinct from 1 then
    raise exception 'Worked example did not reconcile';
  end if;
  if result_a -> 'already_finalized' is distinct from 'false'::jsonb
    or public.finalize_workspace_setup(jsonb_set(example, '{opening_date}', '"2027-01-01"'), '0')
      is distinct from (result_a || '{"already_finalized":true}'::jsonb) then
    raise exception 'A repeat request overwrote saved data or duplicated records';
  end if;

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_b))::text, true);
  perform public.ensure_profile();
  if public.get_workspace_setup(true) is distinct from '{"opening_date":null,"data_version":"0"}'::jsonb
    or exists (select id from finance_private.financial_accounts)
    or exists (select name from finance_private.categories)
    or exists (select id from finance_private.obligations)
    or exists (select id from finance_private.savings_goals) then
    raise exception 'User B could read user A data';
  end if;

  result_b := public.finalize_workspace_setup('{
    "opening_date":"2026-11-30",
    "accounts":[{"name":"Bank Nizwa","account_type":"bank","amount_baisa":"0"},{"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}],
    "obligations":[{"kind":"payable","counterparty":"Test lender","amount_baisa":"50"}],
    "savings":[{"name":"Zero reserve","amount_baisa":"0"}]
  }', '0');
  if result_b ->> 'opening_date' is distinct from '2026-11-30'
    or result_b #>> '{totals,available}' is distinct from '0'
    or result_b #>> '{totals,cash}' is distinct from '0'
    or result_b #>> '{totals,net}' is distinct from '-50'
    or jsonb_array_length(result_b -> 'categories') is distinct from 9 then
    raise exception 'Zero balances or liabilities exceeding cash did not reconcile';
  end if;
  user_b_account := (result_b #>> '{accounts,0,id}')::uuid;

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  if exists (select id from finance_private.financial_accounts where id = user_b_account)
    or public.get_workspace_setup(true) is distinct from (result_a - 'already_finalized') then
    raise exception 'User A has unexpected setup visibility';
  end if;
  begin
    insert into finance_private.categories (user_id, name, kind) values (user_b, 'Cross-owner test', 'income');
    raise exception 'Cross-owner write unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into finance_private.obligations (user_id, kind, counterparty, account_id, opening_outstanding_baisa)
      values (user_a, 'entrusted', 'Cross-owner test', user_b_account, 1);
    raise exception 'Cross-owner account link unexpectedly succeeded';
  exception when foreign_key_violation then null;
  end;

  perform set_config('request.jwt.claims', (
    claims || '{"amr":[{"method":"password"}]}'::jsonb || jsonb_build_object('sub', user_a)
  )::text, true);
  begin
    perform public.get_workspace_setup();
    raise exception 'A password session could read setup';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.finalize_workspace_setup(example, '0');
    raise exception 'A password session could finalize setup';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local role anon;
do $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  begin
    perform public.get_workspace_setup();
    raise exception 'Anonymous setup read unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.finalize_workspace_setup('{}', '0');
    raise exception 'Anonymous finalization unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;

-- A separate transaction-time fixture checks that exactly the limit can be saved.
reset role;
do $$
declare
  user_id uuid := gen_random_uuid();
begin
  insert into auth.users (id) values (user_id);
  perform set_config('setup_test.cap_user', user_id::text, true);
end;
$$;
set local role authenticated;
do $$
declare
  result jsonb;
begin
  perform set_config('request.jwt.claims', jsonb_build_object(
    'role','authenticated','is_anonymous',false,'app_metadata','{"provider":"google"}'::jsonb,
    'amr','[{"method":"oauth"}]'::jsonb,'sub',current_setting('setup_test.cap_user')
  )::text, true);
  perform public.ensure_profile();
  result := public.finalize_workspace_setup('{
    "opening_date":"2026-12-01",
    "accounts":[{"name":"Bank Nizwa","account_type":"bank","amount_baisa":"1000"},{"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}],
    "obligations":[{"kind":"payable","counterparty":"Existing lender","amount_baisa":"500"}],
    "savings":[{"name":"Exact cap","amount_baisa":"500"}]
  }', '0');
  if result #>> '{totals,available}' is distinct from '0'
    or result #>> '{totals,allocated}' is distinct from '500' then
    raise exception 'Exact allocation cap could not be saved';
  end if;
end;
$$;

rollback;
select 'Opening setup SQL assertions passed' as result;
