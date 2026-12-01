-- Run as the migration role. All fixtures and writes roll back.
begin;

create function pg_temp.principal_payload(kind text, amount text, posted_on date, account uuid, person text default 'Same person')
returns jsonb language sql as $$
  select jsonb_build_object('kind', kind, 'amount_baisa', amount, 'effective_on', posted_on, 'account_id', account,
    'description', kind, 'counterparty', person);
$$;

create function pg_temp.save_principal(operation text, direction text, obligation uuid, transaction_id uuid, payload jsonb)
returns uuid language sql as $$
  select public.save_principal_movement(operation, direction, obligation, transaction_id, payload,
    public.get_workspace_setup() ->> 'data_version');
$$;

create function pg_temp.expect_principal_error(
  operation text, direction text, obligation uuid, transaction_id uuid, payload jsonb, expected_code text, version text default null
) returns void language plpgsql as $$
begin
  perform public.save_principal_movement(operation, direction, obligation, transaction_id, payload,
    coalesce(version, public.get_workspace_setup() ->> 'data_version'));
  raise exception 'Expected % from % %', expected_code, direction, operation;
exception when others then
  if sqlstate <> expected_code then raise; end if;
end;
$$;

create function pg_temp.check_position(cash text, receivable text, entrusted text, payable text, allocated text,
  assets text, net text, available text) returns void language plpgsql as $$
declare
  actual jsonb := public.get_principal_workspace('receivable');
  expected jsonb := jsonb_build_object('cash_baisa', cash, 'receivables_baisa', receivable, 'entrusted_baisa', entrusted,
    'payables_baisa', payable, 'allocated_baisa', allocated, 'assets_baisa', assets, 'net_baisa', net, 'available_baisa', available);
begin
  if not actual @> expected then
    raise exception 'Financial position differs. Expected %, got %', expected,
      (select jsonb_object_agg(key, actual -> key) from jsonb_object_keys(expected) key);
  end if;
  if not public.get_entrusted_workspace() @> expected then
    raise exception 'Entrusted workspace and principal workspace totals differ';
  end if;
end;
$$;

grant execute on function pg_temp.principal_payload(text,text,date,uuid,text),
  pg_temp.save_principal(text,text,uuid,uuid,jsonb),
  pg_temp.expect_principal_error(text,text,uuid,uuid,jsonb,text,text),
  pg_temp.check_position(text,text,text,text,text,text,text,text) to authenticated;

do $$
declare
  user_a uuid := gen_random_uuid();
  user_b uuid := gen_random_uuid();
  routine regprocedure;
begin
  insert into auth.users (id) values (user_a), (user_b);
  perform set_config('principal_test.user_a', user_a::text, true);
  perform set_config('principal_test.user_b', user_b::text, true);
  foreach routine in array array[
    'public.get_principal_workspace(text,uuid,integer)'::regprocedure,
    'public.save_principal_movement(text,text,uuid,uuid,jsonb,text)'::regprocedure,
    'finance_private.principal_closing_balances(uuid)'::regprocedure,
    'finance_private.validate_principal_history(uuid,date)'::regprocedure,
    'finance_private.current_financial_position(date,jsonb)'::regprocedure
  ] loop
    if not has_function_privilege('authenticated', routine, 'EXECUTE')
      or has_function_privilege('anon', routine, 'EXECUTE')
      or has_function_privilege('service_role', routine, 'EXECUTE')
      or exists (select 1 from pg_catalog.pg_proc p, lateral aclexplode(p.proacl) acl
        where p.oid = routine and acl.grantee = 0)
      or (select prosecdef from pg_catalog.pg_proc where oid = routine) then
      raise exception 'Unexpected grants or security mode on %', routine;
    end if;
  end loop;
  if has_schema_privilege('anon', 'finance_private', 'USAGE')
    or has_column_privilege('authenticated', 'finance_private.obligations', 'kind', 'UPDATE')
    or has_column_privilege('authenticated', 'finance_private.obligations', 'user_id', 'UPDATE')
    or has_column_privilege('authenticated', 'finance_private.financial_transactions', 'obligation_id', 'UPDATE')
    or exists (select 1 from pg_catalog.pg_class where oid in (
      'finance_private.obligations'::regclass, 'finance_private.financial_transactions'::regclass
    ) and not relrowsecurity) then
    raise exception 'Unexpected schema/table privileges or RLS';
  end if;
end;
$$;

set local role authenticated;

do $$
declare
  user_a uuid := current_setting('principal_test.user_a')::uuid;
  user_b uuid := current_setting('principal_test.user_b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  starts date := (statement_timestamp() at time zone 'Asia/Muscat')::date - 16;
  setup jsonb := '{
    "accounts":[
      {"name":"Bank Nizwa","account_type":"bank","amount_baisa":"1000000"},
      {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"},
      {"name":"Cash","account_type":"cash","amount_baisa":"0"}
    ],
    "obligations":[
      {"kind":"entrusted","counterparty":"Same person","amount_baisa":"200000","account_index":1},
      {"kind":"receivable","counterparty":"Same person","amount_baisa":"150000"},
      {"kind":"payable","counterparty":"Same person","amount_baisa":"100000","original_amount_baisa":"950000"}
    ],
    "savings":[{"name":"Emergency","amount_baisa":"100000"}]
  }';
  opening_snapshot jsonb;
  snapshot jsonb;
  baseline_rec uuid;
  baseline_pay uuid;
  baseline_rec_payment uuid := gen_random_uuid();
  nizwa uuid;
  muscat uuid;
  cash_account uuid;
  lent uuid := gen_random_uuid();
  loan_start uuid := gen_random_uuid();
  received uuid := gen_random_uuid();
  debt uuid := gen_random_uuid();
  debt_start uuid := gen_random_uuid();
  paid uuid := gen_random_uuid();
  isolated_debt uuid := gen_random_uuid();
  isolated_start uuid := gen_random_uuid();
  failed_lending uuid := gen_random_uuid();
  failed_lending_transaction uuid := gen_random_uuid();
  other_users_account uuid;
  expense_category uuid;
  income_category uuid;
  old_version text;
  payload jsonb;
  view jsonb;
begin
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(setup || jsonb_build_object('opening_date', starts), '0');
  opening_snapshot := public.get_workspace_setup(true) - 'data_version';
  select id into strict nizwa from finance_private.financial_accounts where name = 'Bank Nizwa';
  select id into strict muscat from finance_private.financial_accounts where name = 'Bank Muscat';
  select id into strict cash_account from finance_private.financial_accounts where name = 'Cash';
  select id into strict baseline_rec from finance_private.obligations where kind = 'receivable';
  select id into strict baseline_pay from finance_private.obligations where kind = 'payable';
  select id into expense_category from finance_private.categories where kind = 'expense' limit 1;
  select id into income_category from finance_private.categories where kind = 'income' limit 1;

  view := public.get_principal_workspace('receivable', baseline_rec);
  if view -> 'transactions' <> '[]'::jsonb or view #>> '{arrangements,0,original_baisa}' is not null
    or view #>> '{arrangements,0,outstanding_baisa}' is distinct from '150000' then
    raise exception 'Opening receivable generated a movement or invented original metadata';
  end if;
  perform pg_temp.check_position('1000000','150000','200000','100000','100000','1150000','850000','600000');
  perform pg_temp.save_principal('create', 'receivable', baseline_rec, baseline_rec_payment,
    pg_temp.principal_payload('principal_collected', '50000', starts + 2, nizwa));
  perform pg_temp.save_principal('create', 'payable', baseline_pay, gen_random_uuid(),
    pg_temp.principal_payload('principal_repaid', '40000', starts + 2, nizwa));
  perform pg_temp.check_position('1010000','100000','200000','60000','100000','1110000','850000','650000');

  old_version := public.get_workspace_setup() ->> 'data_version';
  payload := pg_temp.principal_payload('principal_lent', '80000', starts, nizwa)
    || jsonb_build_object('due_on', starts + 45, 'notes', 'Fixture note');
  perform public.save_principal_movement('create', 'receivable', lent, loan_start, payload, old_version);
  if public.save_principal_movement('create', 'receivable', lent, loan_start, payload, old_version) is distinct from lent
    or (select count(*) from finance_private.financial_transactions where obligation_id = lent) <> 1 then
    raise exception 'An identical origination retry duplicated data or returned the wrong ID';
  end if;
  perform pg_temp.expect_principal_error('create', 'receivable', lent, loan_start,
    payload || '{"amount_baisa":"80001"}', 'PT409', old_version);
  perform pg_temp.expect_principal_error('create', 'receivable', gen_random_uuid(), gen_random_uuid(),
    payload, 'PT409', old_version);
  perform pg_temp.expect_principal_error('create', 'payable', gen_random_uuid(), loan_start,
    pg_temp.principal_payload('principal_borrowed', '70000', starts + 1, muscat), 'PT409');
  perform pg_temp.check_position('930000','180000','200000','60000','100000','1110000','850000','570000');

  perform pg_temp.save_principal('create', 'payable', debt, debt_start,
    pg_temp.principal_payload('principal_borrowed', '70000', starts + 1, muscat));
  perform pg_temp.check_position('1000000','180000','200000','130000','100000','1180000','850000','570000');
  perform pg_temp.save_principal('create', 'receivable', lent, received,
    pg_temp.principal_payload('principal_collected', '30000', starts + 4, nizwa));
  perform pg_temp.save_principal('create', 'payable', debt, paid,
    pg_temp.principal_payload('principal_repaid', '20000', starts + 4, muscat));
  perform pg_temp.check_position('1010000','150000','200000','110000','100000','1160000','850000','600000');
  if (public.get_workspace_setup(true) - 'data_version') is distinct from opening_snapshot
    or exists (select id from finance_private.financial_transactions where kind in ('income', 'expense') or category_id is not null) then
    raise exception 'Principal activity changed the opening snapshot or entered ordinary totals';
  end if;

  snapshot := public.get_principal_workspace('receivable', lent);
  if snapshot #>> '{arrangements,0,original_baisa}' is distinct from '80000'
    or snapshot #>> '{arrangements,0,repaid_baisa}' is distinct from '30000'
    or snapshot #>> '{arrangements,0,due_on}' is distinct from (starts + 45)::text then
    raise exception 'Incorrect principal history details';
  end if;
  perform pg_temp.expect_principal_error('create', 'receivable', lent, gen_random_uuid(),
    pg_temp.principal_payload('principal_collected', '50001', starts + 5, nizwa), 'P7002');
  perform pg_temp.expect_principal_error('create', 'payable', debt, gen_random_uuid(),
    pg_temp.principal_payload('principal_repaid', '50001', starts + 5, nizwa), 'P7002');
  perform pg_temp.expect_principal_error('create', 'payable', debt, gen_random_uuid(),
    pg_temp.principal_payload('principal_repaid', '1', starts + 5, cash_account), 'PT422');
  perform pg_temp.expect_principal_error('create', 'receivable', failed_lending, failed_lending_transaction,
    pg_temp.principal_payload('principal_lent', '1', starts + 2, cash_account), 'PT422');
  if exists (select id from finance_private.obligations where id = failed_lending)
    or exists (select id from finance_private.financial_transactions where id = failed_lending_transaction) then
    raise exception 'Failed origination left a partial arrangement or movement';
  end if;
  perform pg_temp.expect_principal_error('create', 'receivable', baseline_rec, gen_random_uuid(),
    pg_temp.principal_payload('principal_collected', '1', starts - 1, nizwa), 'P5003');
  perform pg_temp.expect_principal_error('create', 'receivable', lent, gen_random_uuid(),
    pg_temp.principal_payload('principal_collected', '0', starts + 5, nizwa), '22023');
  perform pg_temp.expect_principal_error('create', 'receivable', lent, gen_random_uuid(),
    pg_temp.principal_payload('principal_collected', '1.001', starts + 5, nizwa), '22023');
  perform pg_temp.expect_principal_error('create', 'receivable', lent, gen_random_uuid(),
    pg_temp.principal_payload('principal_collected', '9223372036854775808', starts + 5, nizwa), '22003');
  perform pg_temp.expect_principal_error('create', 'receivable', baseline_rec, gen_random_uuid(),
    pg_temp.principal_payload('principal_lent', '1', starts + 2, nizwa), 'PT409');
  perform pg_temp.expect_principal_error('create', 'payable', baseline_rec, gen_random_uuid(),
    pg_temp.principal_payload('principal_repaid', '1', starts + 2, nizwa), 'PT404');
  perform pg_temp.expect_principal_error('void', 'receivable', lent, loan_start, '{}', 'P7001');
  perform pg_temp.expect_principal_error('edit', 'receivable', lent, loan_start,
    pg_temp.principal_payload('principal_lent', '80000', starts + 5, nizwa), 'P7001');
  perform pg_temp.expect_principal_error('edit', 'receivable', lent, loan_start,
    pg_temp.principal_payload('principal_lent', '29999', starts + 1, nizwa), 'P7002');
  if public.get_principal_workspace('receivable', lent) is distinct from snapshot then
    raise exception 'Rejected operations changed balances, version, or history';
  end if;

  perform pg_temp.save_principal('edit', 'receivable', lent, received,
    pg_temp.principal_payload('principal_collected', '30000', starts + 5, muscat));
  perform pg_temp.save_principal('void', 'receivable', lent, received, '{}');
  if public.get_principal_workspace('receivable', lent) #>> '{arrangements,0,outstanding_baisa}' is distinct from '80000' then
    raise exception 'Accepted edit or void failed to preserve history and reconcile';
  end if;

  perform pg_temp.save_principal('create', 'receivable', lent, gen_random_uuid(),
    pg_temp.principal_payload('principal_collected', '80000', starts + 6, nizwa));
  perform pg_temp.save_principal('create', 'payable', debt, gen_random_uuid(),
    pg_temp.principal_payload('principal_repaid', '50000', starts + 6, muscat));
  if public.get_principal_workspace('receivable', lent) #>> '{arrangements,0,status}' is distinct from 'settled'
    or public.get_principal_workspace('payable', debt) #>> '{arrangements,0,status}' is distinct from 'settled' then
    raise exception 'Full repayment did not settle both directions';
  end if;
  perform pg_temp.check_position('1010000','100000','200000','60000','100000','1110000','850000','650000');

  snapshot := public.get_principal_workspace('receivable', baseline_rec);
  perform pg_temp.expect_principal_error('opening', 'receivable', baseline_rec, null, '{"amount_baisa":"49999"}', 'P7002');
  perform pg_temp.expect_principal_error('opening', 'payable', baseline_pay, null, '{"amount_baisa":"950001"}', 'P7003');
  perform pg_temp.expect_principal_error('opening', 'payable', baseline_pay, null, '{"amount_baisa":"750000"}', 'P5004');
  perform pg_temp.expect_principal_error('opening', 'payable', baseline_pay, null,
    jsonb_build_object('amount_baisa','100000','original_on',starts + 1), 'P7004');
  if public.get_principal_workspace('receivable', baseline_rec) is distinct from snapshot then
    raise exception 'Rejected opening corrections changed history';
  end if;
  perform pg_temp.save_principal('opening', 'receivable', baseline_rec, null, '{"amount_baisa":"50000"}');
  perform pg_temp.save_principal('opening', 'payable', baseline_pay, null,
    jsonb_build_object('amount_baisa','120000','original_amount_baisa','150000','original_on',starts - 30));
  perform pg_temp.check_position('1010000','0','200000','80000','100000','1010000','730000','630000');
  view := public.get_principal_workspace('receivable', baseline_rec);
  if view -> 'transactions' is distinct from snapshot -> 'transactions'
    or view #>> '{arrangements,0,opening_baisa}' is distinct from '50000'
    or view #>> '{arrangements,0,status}' is distinct from 'settled' then
    raise exception 'Opening correction did not preserve the transactions';
  end if;
  view := public.get_principal_workspace('payable', baseline_pay);
  if view #>> '{arrangements,0,repaid_baisa}' is distinct from '40000'
    or view #>> '{arrangements,0,repaid_total_baisa}' is distinct from '70000'
    or view #>> '{arrangements,0,original_on}' is distinct from (starts - 30)::text then
    raise exception 'Opening original details or lifetime repayments did not reconcile';
  end if;

  -- Keeping current cash positive would hide the intervening negative day if only today's balance were checked.
  perform pg_temp.save_principal('create', 'payable', isolated_debt, isolated_start,
    pg_temp.principal_payload('principal_borrowed', '50000', starts + 1, cash_account));
  perform public.save_core_transaction('create', gen_random_uuid(), jsonb_build_object('kind','expense',
    'amount_baisa','35000','effective_on',starts + 5,'source_account_id',cash_account,'category_id',expense_category,
    'description','Spent the proceeds'), public.get_workspace_setup() ->> 'data_version');
  view := public.get_principal_workspace('payable', isolated_debt);
  if view ->> 'payables_baisa' is distinct from '130000' or view ->> 'available_baisa' is distinct from '595000' then
    raise exception 'Spent borrowed cash unexpectedly reduced outstanding principal';
  end if;
  perform public.save_core_transaction('create', gen_random_uuid(), jsonb_build_object('kind','income',
    'amount_baisa','65000','effective_on',starts + 8,'destination_account_id',cash_account,'category_id',income_category,
    'description','Later replenishment'), public.get_workspace_setup() ->> 'data_version');
  snapshot := public.get_principal_workspace('payable', isolated_debt);
  perform pg_temp.expect_principal_error('edit', 'payable', isolated_debt, isolated_start,
    pg_temp.principal_payload('principal_borrowed', '50000', starts + 6, cash_account), 'PT422');
  perform pg_temp.expect_principal_error('edit', 'payable', isolated_debt, isolated_start,
    pg_temp.principal_payload('principal_borrowed', '50000', starts + 2, muscat), 'PT422');
  perform pg_temp.expect_principal_error('void', 'payable', isolated_debt, isolated_start, '{}', 'PT422');
  if public.get_principal_workspace('payable', isolated_debt) is distinct from snapshot then
    raise exception 'Backdated failures changed the workspace';
  end if;
  perform pg_temp.save_principal('edit', 'payable', isolated_debt, isolated_start,
    pg_temp.principal_payload('principal_borrowed', '45000', starts + 2, cash_account, 'Corrected person'));
  if public.get_principal_workspace('payable', isolated_debt) #>> '{arrangements,0,outstanding_baisa}' is distinct from '45000'
    or public.get_principal_workspace('payable', isolated_debt) #>> '{arrangements,0,counterparty}' is distinct from 'Corrected person' then
    raise exception 'Accepted origination correction failed to update linked metadata';
  end if;

  -- Future-dated principal is kept in history without changing today's totals.
  old_version := public.get_principal_workspace('payable') ->> 'payables_baisa';
  payload := pg_temp.principal_payload('principal_borrowed', '1', starts + 17, muscat);
  declare future_key uuid := gen_random_uuid(); future_tx uuid := gen_random_uuid();
  begin
    perform pg_temp.save_principal('create', 'payable', future_key, future_tx, payload);
    view := public.get_principal_workspace('payable', future_key);
    if view #>> '{arrangements,0,status}' is distinct from 'upcoming' or view ->> 'payables_baisa' is distinct from old_version then
      raise exception 'Future principal changed current balances';
    end if;
    perform pg_temp.save_principal('void', 'payable', future_key, future_tx, '{}');
    if public.get_principal_workspace('payable', future_key) #>> '{arrangements,0,status}' is distinct from 'voided' then
      raise exception 'Voided origination lost its history';
    end if;
  end;
  if (select sum(amount_baisa) from finance_private.financial_transactions where category_id is not null and kind = 'expense') <> 35000
    or (select sum(amount_baisa) from finance_private.financial_transactions where category_id is not null and kind = 'income') <> 65000
    or public.get_entrusted_workspace() ->> 'entrusted_baisa' is distinct from '200000' then
    raise exception 'Ordinary activity or same-person entrusted money was affected';
  end if;
  perform set_config('principal_test.edited_payment', received::text, true);
  perform set_config('principal_test.edited_origination', isolated_start::text, true);

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_b))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(setup || jsonb_build_object('opening_date', starts + 1,
    'obligations', '[]'::jsonb, 'savings', '[]'::jsonb), '0');
  select id into strict other_users_account from finance_private.financial_accounts where name = 'Bank Nizwa';
  view := public.get_principal_workspace('receivable', lent);
  if view -> 'arrangements' <> '[]'::jsonb or view -> 'transactions' <> '[]'::jsonb
    or view ->> 'opening_date' <> (starts + 1)::text then
    raise exception 'User B can see User A records or has the wrong opening date';
  end if;
  perform pg_temp.expect_principal_error('edit', 'receivable', lent, loan_start,
    pg_temp.principal_payload('principal_lent', '1', starts + 2, nizwa), 'PT404');
  perform pg_temp.expect_principal_error('create', 'payable', gen_random_uuid(), gen_random_uuid(),
    pg_temp.principal_payload('principal_borrowed', '1', starts + 2, nizwa), 'PT404');
  begin
    insert into finance_private.financial_transactions (
      id, user_id, kind, amount_baisa, effective_on, description, destination_account_id, obligation_id
    ) values (gen_random_uuid(), user_b, 'principal_collected', 1, starts + 2, 'Cross-owner reference',
      other_users_account, lent);
    raise exception 'Same-owner foreign key accepted a cross-owner obligation';
  exception when foreign_key_violation then null;
  end;
  perform set_config('request.jwt.claims',
    (claims || '{"app_metadata":{"provider":"email"}}'::jsonb || jsonb_build_object('sub', user_a))::text, true);
  begin
    perform public.get_principal_workspace('receivable');
    raise exception 'Non-Google user read principal data';
  exception when insufficient_privilege then null;
  end;
  perform pg_temp.expect_principal_error('opening', 'payable', baseline_pay, null, '{}', '42501', '1');
end;
$$;

set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
do $$
begin
  begin
    perform public.get_principal_workspace('receivable');
    raise exception 'Anonymous read succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_principal_movement('opening','payable',gen_random_uuid(),null,'{}','1');
    raise exception 'Anonymous write succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
do $$
declare
  owner_id uuid := current_setting('principal_test.user_a')::uuid;
  payment uuid := current_setting('principal_test.edited_payment')::uuid;
  origination uuid := current_setting('principal_test.edited_origination')::uuid;
begin
  if (select count(*) from finance_private.transaction_revisions where user_id = owner_id) <> 4
    or (select count(*) from finance_private.transaction_revisions where transaction_id = payment) <> 2
    or (select previous_values ->> 'counterparty' from finance_private.transaction_revisions
      where transaction_id = origination) is distinct from 'Same person' then
    raise exception 'Revision history does not match accepted edits and voids';
  end if;
end;
$$;
select 'Receivables and payables acceptance checks passed' as result;
rollback;
