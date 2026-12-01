-- Run as the migration role. All users, records, and changes roll back.
begin;

do $$
declare
  user_a uuid := gen_random_uuid();
  user_b uuid := gen_random_uuid();
  routine regprocedure;
  relation regclass;
begin
  insert into auth.users (id) values (user_a), (user_b);
  perform set_config('core_test.user_a', user_a::text, true);
  perform set_config('core_test.user_b', user_b::text, true);

  foreach relation in array array['finance_private.financial_transactions'::regclass, 'finance_private.transaction_revisions'::regclass] loop
    if not (select relrowsecurity from pg_class where oid = relation)
      or has_any_column_privilege('anon', relation, 'SELECT, INSERT, UPDATE, REFERENCES')
      or has_table_privilege('authenticated', relation, 'DELETE') then
      raise exception 'Unexpected table grants or RLS on %', relation;
    end if;
  end loop;
  foreach routine in array array[
    'public.get_core_workspace(text,uuid,integer)'::regprocedure,
    'public.save_core_account(text,uuid,jsonb,text)'::regprocedure,
    'public.save_core_category(text,uuid,jsonb,text)'::regprocedure,
    'public.save_core_transaction(text,uuid,jsonb,text)'::regprocedure
  ] loop
    if not has_function_privilege('authenticated', routine, 'EXECUTE')
      or has_function_privilege('anon', routine, 'EXECUTE')
      or has_function_privilege('service_role', routine, 'EXECUTE')
      or (select prosecdef from pg_proc where oid = routine)
      or exists (select 1 from pg_proc p, lateral aclexplode(p.proacl) acl where p.oid = routine and acl.grantee = 0) then
      raise exception 'Unexpected RPC security on %', routine;
    end if;
  end loop;
end;
$$;

set local role authenticated;
do $$
declare
  user_a uuid := current_setting('core_test.user_a')::uuid;
  user_b uuid := current_setting('core_test.user_b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  day_zero date := today - 15;
  opening jsonb := jsonb_build_object('opening_date', day_zero, 'accounts', '[
    {"name":"Bank Nizwa","account_type":"bank","amount_baisa":"100000"},
    {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}]'::jsonb, 'obligations', '[]'::jsonb, 'savings', '[]'::jsonb);
  a uuid;
  b uuid;
  c uuid := gen_random_uuid();
  other_account uuid;
  income_category uuid;
  expense_category uuid;
  custom_category uuid := gen_random_uuid();
  first_income uuid := gen_random_uuid();
  transfer uuid := (left(gen_random_uuid()::text, 35) || 'e')::uuid;
  later_expense uuid := (left(transfer::text, 35) || '0')::uuid;
  closing_expense uuid := gen_random_uuid();
  future_income uuid := gen_random_uuid();
  result jsonb;
  snapshot jsonb;
  transfer_details jsonb;
  income_details jsonb;
  expense_details jsonb;
  version text;
  error_detail text;
begin
  -- A second workspace has the maximum legal opening reserve.
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_b))::text, true);
  perform public.ensure_profile();
  result := public.finalize_workspace_setup(
    jsonb_set(opening, '{accounts,0,amount_baisa}', '"60000"')
    || '{"obligations":[{"kind":"payable","counterparty":"B","amount_baisa":"20000"}],
      "savings":[{"name":"B reserve","amount_baisa":"40000"}]}', '0');
  select (item ->> 'id')::uuid into other_account
  from jsonb_array_elements(result -> 'accounts') item where item ->> 'name' = 'Bank Nizwa';
  begin
    perform public.save_core_account('opening', other_account, '{"amount_baisa":"59999"}', '1');
    raise exception 'Opening change ignored the reserve limit';
  exception when sqlstate 'P5004' then null;
  end;
  if public.get_workspace_setup(true) #>> '{totals,cash}' <> '60000'
    or public.get_workspace_setup() ->> 'data_version' <> '1' then
    raise exception 'Rejected opening limit change modified workspace B';
  end if;

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  perform public.ensure_profile();
  result := public.finalize_workspace_setup(opening, '0');
  select (item ->> 'id')::uuid into a from jsonb_array_elements(result -> 'accounts') item where item ->> 'name' = 'Bank Nizwa';
  select (item ->> 'id')::uuid into b from jsonb_array_elements(result -> 'accounts') item where item ->> 'name' = 'Bank Muscat';

  result := public.get_core_workspace('accounts');
  if jsonb_array_length(result -> 'accounts') <> 2 or result #>> '{accounts,1,current_baisa}' <> '100000'
    or jsonb_array_length(public.get_core_workspace('transactions') -> 'transactions') <> 0 then
    raise exception 'Opening accounts did not load or created activity';
  end if;
  if public.get_core_workspace('account', other_account) -> 'accounts' <> '[]'::jsonb then
    raise exception 'Read exposed a different owner account';
  end if;
  begin
    perform public.save_core_account('opening', other_account, '{"amount_baisa":"0"}', '1');
    raise exception 'A cross-owner account write was accepted';
  exception when sqlstate 'PT404' then null;
  end;

  perform public.save_core_account('create', c, jsonb_build_object('name','New cash','account_type','cash',
    'amount_baisa','100000','opening_date',day_zero + 2), '1');
  if public.get_workspace_setup(true) #>> '{totals,cash}' <> '100000' then
    raise exception 'A later account was included in the workspace opening totals';
  end if;
  perform public.save_core_account('details', c, '{"name":"Updated cash","account_type":"e_wallet"}', '2');
  perform public.save_core_category('create', custom_category, '{"name":"Food","kind":"expense"}', '3');
  perform public.save_core_category('rename', custom_category, '{"name":"Food updated"}', '4');
  expense_category := custom_category;
  select (item ->> 'id')::uuid into income_category
  from jsonb_array_elements(public.get_core_workspace('categories') -> 'categories') item where item ->> 'kind' = 'income' limit 1;

  income_details := jsonb_build_object('kind','income','destination_account_id',a,'category_id',income_category,
    'amount_baisa','50000','effective_on',day_zero + 1,'description','First income');
  expense_details := jsonb_build_object('kind','expense','source_account_id',a,'category_id',expense_category,
    'amount_baisa','120000','effective_on',day_zero + 4,'description','Later expense');
  transfer_details := jsonb_build_object('kind','transfer','source_account_id',a,'destination_account_id',b,
    'amount_baisa','30000','effective_on',day_zero + 3,'description','Transfer A to B');

  begin
    perform public.save_core_transaction('create', gen_random_uuid(), income_details || jsonb_build_object('effective_on', day_zero - 1), '5');
    raise exception 'Transaction before the workspace date was allowed';
  exception when sqlstate 'P5003' then null;
  end;
  begin
    perform public.save_core_transaction('create', gen_random_uuid(), income_details || jsonb_build_object('destination_account_id', c), '5');
    raise exception 'Transaction before the relevant account date was allowed';
  exception when sqlstate 'P5003' then null;
  end;
  begin
    perform public.save_core_transaction('create', gen_random_uuid(), income_details || jsonb_build_object('category_id', expense_category), '5');
    raise exception 'Incorrect category kind was allowed';
  exception when sqlstate 'P5005' then null;
  end;
  begin
    perform public.save_core_transaction('create', gen_random_uuid(), income_details || jsonb_build_object('destination_account_id', other_account), '5');
    raise exception 'Cross-owner RPC reference was allowed';
  exception when sqlstate 'PT404' then null;
  end;
  begin
    insert into finance_private.financial_transactions (id, user_id, kind, amount_baisa, effective_on, description, category_id, destination_account_id)
    values (gen_random_uuid(), user_a, 'income', 100, day_zero, 'FK test', income_category, other_account);
    raise exception 'Same-owner foreign key allowed another user account';
  exception when foreign_key_violation then null;
  end;
  begin
    perform public.save_core_transaction('create', gen_random_uuid(), transfer_details || jsonb_build_object('destination_account_id', a), '5');
    raise exception 'Transfer to the same account was allowed';
  exception when check_violation then null;
  end;
  begin
    perform public.save_core_transaction('create', gen_random_uuid(), income_details || '{"kind":"borrow"}', '5');
    raise exception 'Future milestone operation was accepted';
  exception when invalid_parameter_value then null;
  end;

  perform public.save_core_transaction('create', first_income, income_details, '5');
  -- An identical retry uses the stable transaction ID and leaves the version unchanged.
  if public.save_core_transaction('create', first_income, income_details, '5') <> first_income
    or public.get_workspace_setup() ->> 'data_version' <> '6' then
    raise exception 'An identical create retry changed the ledger';
  end if;
  begin
    perform public.save_core_transaction('create', first_income, income_details || '{"amount_baisa":"50001"}', '5');
    raise exception 'A different payload reused an existing ID';
  exception when sqlstate 'PT409' then null;
  end;
  perform public.save_core_transaction('create', gen_random_uuid(), expense_details, '6');
  perform public.save_core_transaction('create', gen_random_uuid(), income_details ||
    jsonb_build_object('effective_on', day_zero + 9, 'amount_baisa', '100000'), '7');
  snapshot := public.get_core_workspace('account', a);
  if snapshot #>> '{accounts,0,current_baisa}' <> '130000' then
    raise exception 'Current balance should be positive before exercising backdated writes';
  end if;

  begin
    perform public.save_core_transaction('create', gen_random_uuid(), expense_details ||
      jsonb_build_object('effective_on', day_zero + 2, 'amount_baisa', '40000'), '8');
    raise exception 'Backdated expense with a later negative day succeeded';
  exception when sqlstate 'PT422' then
    get stacked diagnostics error_detail = pg_exception_detail;
    if (error_detail::jsonb ->> 'date')::date <> day_zero + 4 then
      raise exception 'Expected the later negative date, got %', error_detail;
    end if;
  end;
  begin
    perform public.save_core_transaction('edit', first_income, income_details || '{"amount_baisa":"10000"}', '8');
    raise exception 'Edit with a later negative day succeeded';
  exception when sqlstate 'PT422' then null;
  end;
  begin
    perform public.save_core_transaction('void', first_income, '{}', '8');
    raise exception 'Void with a later negative day succeeded';
  exception when sqlstate 'PT422' then null;
  end;
  if public.get_core_workspace('account', a) is distinct from snapshot then
    raise exception 'Failed backdated writes changed the balance, version, or history';
  end if;

  perform public.save_core_transaction('create', transfer, transfer_details, '8');
  perform public.save_core_transaction('create', later_expense, expense_details ||
    jsonb_build_object('source_account_id', b, 'amount_baisa', '20000', 'effective_on', day_zero + 5), '9');
  snapshot := public.get_core_workspace('transactions');
  begin
    perform public.save_core_transaction('edit', transfer, transfer_details ||
      jsonb_build_object('destination_account_id', c, 'effective_on', day_zero + 6), '10');
    raise exception 'Transfer edit ignored the old destination later balance';
  exception when sqlstate 'PT422' then
    get stacked diagnostics error_detail = pg_exception_detail;
    if error_detail::jsonb ->> 'account' <> 'Bank Muscat' or (error_detail::jsonb ->> 'date')::date <> day_zero + 5 then
      raise exception 'Transfer failed for the wrong account or date';
    end if;
  end;
  begin
    perform public.save_core_transaction('edit', transfer, transfer_details || '{"amount_baisa":"30001"}', '10');
    raise exception 'Transfer edit ignored the later source balance';
  exception when sqlstate 'PT422' then null;
  end;
  if public.get_core_workspace('transactions') is distinct from snapshot then
    raise exception 'Rejected transfer edit left partial changes';
  end if;

  -- B has no prior cash on this date. Its lower-ID debit and incoming transfer
  -- must be netted as one day instead of imposing an order on the two records.
  perform public.save_core_transaction('edit', transfer, transfer_details ||
    jsonb_build_object('effective_on', day_zero + 5, 'amount_baisa', '25000'), '10');
  if public.get_core_workspace('account', a) #>> '{accounts,0,current_baisa}' <> '105000'
    or public.get_core_workspace('account', b) #>> '{accounts,0,current_baisa}' <> '5000' then
    raise exception 'Accepted transfer edit did not update both balances';
  end if;

  snapshot := public.get_core_workspace('account', a);
  perform public.save_core_account('opening', a, '{"amount_baisa":"95000"}', '11');
  result := public.get_core_workspace('account', a);
  if result #>> '{accounts,0,opening_baisa}' <> '95000' or result #>> '{accounts,0,current_baisa}' <> '100000'
    or result -> 'transactions' is distinct from snapshot -> 'transactions' then
    raise exception 'Accepted opening correction rewrote history or used the wrong balance';
  end if;
  snapshot := result;
  begin
    perform public.save_core_account('opening', a, '{"amount_baisa":"94999"}', '12');
    raise exception 'An invalid opening correction succeeded';
  exception when sqlstate 'PT422' then null;
  end;
  if public.get_core_workspace('account', a) is distinct from snapshot then
    raise exception 'Rejected opening correction changed the baseline, version, or history';
  end if;
  begin
    perform public.save_core_account('opening', a, '{"amount_baisa":"96000"}', '11');
    raise exception 'A stale opening correction succeeded';
  exception when sqlstate 'PT409' then null;
  end;

  begin
    perform public.save_core_account('deactivate', b, '{}', '12');
    raise exception 'A nonzero account was deactivated';
  exception when sqlstate 'P5001' then null;
  end;
  perform public.save_core_transaction('create', closing_expense, expense_details ||
    jsonb_build_object('source_account_id', b, 'amount_baisa', '5000', 'effective_on', day_zero + 6), '12');
  perform public.save_core_account('deactivate', b, '{}', '13');
  begin
    perform public.save_core_transaction('void', closing_expense, '{}', '14');
    raise exception 'A correction reopened the balance of an inactive account';
  exception when sqlstate 'P5001' then null;
  end;
  begin
    perform public.save_core_transaction('create', gen_random_uuid(), income_details ||
      jsonb_build_object('destination_account_id', b), '14');
    raise exception 'Inactive account accepted a new backdated deposit';
  exception when sqlstate 'P5006' then null;
  end;

  perform public.save_core_category('archive', custom_category, '{}', '14');
  begin
    perform public.save_core_transaction('create', gen_random_uuid(), expense_details, '15');
    raise exception 'Archived category was available for a new expense';
  exception when sqlstate 'P5005' then null;
  end;
  if public.get_core_workspace('account', b) #>> '{accounts,0,deactivated_on}' <> today::text
    or jsonb_array_length(public.get_core_workspace('account', b) -> 'transactions') <> 3 then
    raise exception 'Inactive account lost its history';
  end if;

  perform public.save_core_transaction('create', future_income, income_details ||
    jsonb_build_object('effective_on', today + 1), '15');
  if public.get_core_workspace('account', a) #>> '{accounts,0,current_baisa}' <> '100000' then
    raise exception 'Future movement affected the current balance';
  end if;
  perform public.save_core_transaction('void', future_income, '{}', '16');
  if public.get_core_workspace('transaction', future_income) #>> '{transactions,0,is_voided}' <> 'true' then
    raise exception 'Voided transaction marker was not returned';
  end if;
  if public.get_core_workspace('transactions', null, 50) -> 'transactions' <> '[]'::jsonb then
    raise exception 'History offset failed';
  end if;

  -- A separate authenticated user sees only their own opening workspace.
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_b))::text, true);
  if public.get_core_workspace('account', a) -> 'accounts' <> '[]'::jsonb
    or public.get_core_workspace('transaction', transfer) -> 'transactions' <> '[]'::jsonb
    or exists (select 1 from finance_private.financial_transactions where user_id = user_a)
    or exists (select 1 from finance_private.categories where id = custom_category) then
    raise exception 'Cross-owner reads were exposed';
  end if;
  begin
    perform public.save_core_transaction('void', transfer, '{}', '1');
    raise exception 'Cross-owner void succeeded';
  exception when sqlstate 'PT404' then null;
  end;
  begin
    perform public.save_core_category('rename', custom_category, '{"name":"Cross owner"}', '1');
    raise exception 'Cross-owner category write succeeded';
  exception when sqlstate 'PT404' then null;
  end;
  perform set_config('core_test.transfer', transfer::text, true);
  perform set_config('core_test.future_income', future_income::text, true);

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a, 'amr', '[]'::jsonb))::text, true);
  begin
    perform public.get_core_workspace('accounts');
    raise exception 'Non-OAuth session was accepted';
  exception when insufficient_privilege then null;
  end;
end;
$$;

reset role;
do $$
declare
  owner_id uuid := current_setting('core_test.user_a')::uuid;
begin
  if (select count(*) from finance_private.transaction_revisions r where r.user_id = owner_id) <> 2
    or not exists (select 1 from finance_private.transaction_revisions r
      where r.transaction_id = current_setting('core_test.transfer')::uuid and r.action = 'edit'
        and r.previous_values -> 'amount_baisa' = '"30000"'::jsonb)
    or not exists (select 1 from finance_private.transaction_revisions r
      where r.transaction_id = current_setting('core_test.future_income')::uuid and r.action = 'void') then
    raise exception 'Revision history lost a before-image or retained a failed write';
  end if;
end;
$$;

set local role anon;
do $$
begin
  begin
    perform public.get_core_workspace('accounts');
    raise exception 'Anonymous read succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_core_transaction('void', gen_random_uuid(), '{}', '0');
    raise exception 'Anonymous write succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;
rollback;
