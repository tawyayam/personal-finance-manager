-- Run as the migration role. Test workspaces and writes roll back.
begin;

create function pg_temp.savings_payload(kind text, amount text, day_on date)
returns jsonb language sql as $$
  select jsonb_build_object('kind', kind, 'amount_baisa', amount, 'effective_on', day_on, 'description', kind);
$$;

create function pg_temp.savings_write(operation text, goal uuid, movement uuid, payload jsonb,
  expected text default null, version text default null)
returns uuid language plpgsql as $$
declare
  current_version text := coalesce(version, public.get_workspace_setup() ->> 'data_version');
  saved uuid;
begin
  if movement is null then
    saved := public.save_savings_goal(operation, goal, payload, current_version);
  else
    saved := public.save_savings_movement(operation, goal, movement, payload, current_version);
  end if;
  if expected is not null then raise exception 'Expected % for savings %', expected, operation; end if;
  return saved;
exception when others then
  if sqlstate is distinct from expected then raise; end if;
  return null;
end;
$$;

create function pg_temp.budget_write(month_on date, category uuid, amount text,
  expected text default null, version text default null)
returns date language plpgsql as $$
declare
  saved date;
begin
  saved := public.save_budget_limit(month_on, category, amount,
    coalesce(version, public.get_workspace_setup() ->> 'data_version'));
  if expected is not null then raise exception 'Expected % for budget limit', expected; end if;
  return saved;
exception when others then
  if sqlstate is distinct from expected then raise; end if;
  return null;
end;
$$;

create function pg_temp.expense_write(operation text, tx uuid, account uuid, category uuid, amount text, day_on date, label text)
returns uuid language sql as $$
  select public.save_core_transaction(operation, tx,
    jsonb_build_object('kind', 'expense', 'amount_baisa', amount, 'effective_on', day_on,
      'source_account_id', account, 'category_id', category, 'description', label),
    public.get_workspace_setup() ->> 'data_version');
$$;

create function pg_temp.savings_position(allocated text, available text)
returns void language plpgsql as $$
declare
  expected jsonb := jsonb_build_object('cash_baisa','1000000','receivables_baisa','150000','entrusted_baisa','200000',
    'payables_baisa','100000','allocated_baisa',allocated,'assets_baisa','1150000','net_baisa','850000','available_baisa',available);
begin
  if not public.get_savings_workspace() @> expected or not public.get_entrusted_workspace() @> expected
    or not public.get_principal_workspace('payable') @> expected then
    raise exception 'Financial position does not reconcile at % reserved and % available', allocated, available;
  end if;
end;
$$;

grant execute on function pg_temp.savings_payload(text,text,date),
  pg_temp.savings_write(text,uuid,uuid,jsonb,text,text), pg_temp.budget_write(date,uuid,text,text,text),
  pg_temp.expense_write(text,uuid,uuid,uuid,text,date,text), pg_temp.savings_position(text,text) to authenticated;

do $$
declare
  user_a uuid := gen_random_uuid();
  user_b uuid := gen_random_uuid();
  routine regprocedure;
begin
  insert into auth.users (id) values (user_a), (user_b);
  perform set_config('budget_savings_test.a', user_a::text, true);
  perform set_config('budget_savings_test.b', user_b::text, true);
  foreach routine in array array[
    'public.get_budget_workspace(date,uuid,integer)'::regprocedure,
    'public.save_budget_limit(date,uuid,text,text)'::regprocedure,
    'public.get_savings_workspace(uuid,integer)'::regprocedure,
    'public.save_savings_goal(text,uuid,jsonb,text)'::regprocedure,
    'public.save_savings_movement(text,uuid,uuid,jsonb,text)'::regprocedure
  ] loop
    if not has_function_privilege('authenticated', routine, 'EXECUTE')
      or has_function_privilege('anon', routine, 'EXECUTE') or has_function_privilege('service_role', routine, 'EXECUTE')
      or exists (select 1 from pg_catalog.pg_proc p, lateral aclexplode(p.proacl) acl where p.oid = routine and acl.grantee = 0)
      or (select prosecdef from pg_catalog.pg_proc where oid = routine) then
      raise exception 'Unexpected grants or security mode on %', routine;
    end if;
  end loop;
  if has_schema_privilege('anon', 'finance_private', 'USAGE')
    or has_any_column_privilege('anon', 'finance_private.budgets', 'SELECT, INSERT, UPDATE')
    or has_any_column_privilege('anon', 'finance_private.savings_goals', 'SELECT, INSERT, UPDATE')
    or has_column_privilege('authenticated', 'finance_private.savings_goals', 'started_on', 'UPDATE')
    or has_column_privilege('authenticated', 'finance_private.financial_transactions', 'goal_id', 'UPDATE')
    or exists (select 1 from pg_catalog.pg_class where oid in (
      'finance_private.budgets'::regclass, 'finance_private.budget_category_limits'::regclass,
      'finance_private.savings_goals'::regclass, 'finance_private.financial_transactions'::regclass
    ) and not relrowsecurity) then
    raise exception 'Unexpected table privileges or RLS';
  end if;
end;
$$;

set local role authenticated;

do $$
declare
  user_a uuid := current_setting('budget_savings_test.a')::uuid;
  user_b uuid := current_setting('budget_savings_test.b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  current_month date := date_trunc('month', today::timestamp)::date;
  last_month date := (current_month - interval '1 month')::date;
  following_month date := date_trunc('month', (today + 1)::timestamp)::date;
  starts date := last_month - 8;
  setup jsonb := '{
    "accounts":[{"name":"Bank Nizwa","account_type":"bank","amount_baisa":"1000000"},
      {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}],
    "obligations":[{"kind":"entrusted","counterparty":"Same person","amount_baisa":"200000","account_index":1},
      {"kind":"receivable","counterparty":"Same person","amount_baisa":"150000"},
      {"kind":"payable","counterparty":"Same person","amount_baisa":"100000"}],
    "savings":[{"name":"Opening fixture","amount_baisa":"100000","target_baisa":"120000"},{"name":"Opening zero","amount_baisa":"0"}]
  }';
  opening_goal uuid;
  opening_zero uuid;
  new_goal uuid := gen_random_uuid();
  later_goal uuid := gen_random_uuid();
  future_goal uuid := gen_random_uuid();
  scheduled uuid := gen_random_uuid();
  allocation uuid := gen_random_uuid();
  release uuid := gen_random_uuid();
  opening_release uuid := gen_random_uuid();
  nizwa uuid;
  muscat uuid;
  borrowed uuid := gen_random_uuid();
  category_a uuid;
  category_b uuid;
  income_category uuid;
  categories uuid[];
  expense_a uuid := gen_random_uuid();
  funding_income uuid := gen_random_uuid();
  isolated_goal uuid := gen_random_uuid();
  entrusted_opening uuid;
  payable_opening uuid;
  version text;
  snapshot jsonb;
  data jsonb;
  budget jsonb;
begin
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(setup || jsonb_build_object('opening_date', starts), '0');
  select id into strict nizwa from finance_private.financial_accounts where name = 'Bank Nizwa';
  select id into strict muscat from finance_private.financial_accounts where name = 'Bank Muscat';
  select id into strict opening_goal from finance_private.savings_goals where name = 'Opening fixture';
  select id into strict opening_zero from finance_private.savings_goals where name = 'Opening zero';
  select id into strict entrusted_opening from finance_private.obligations where kind = 'entrusted';
  select id into strict payable_opening from finance_private.obligations where kind = 'payable';
  select array_agg(id order by id) into categories from finance_private.categories where kind = 'expense';
  category_a := categories[1];
  category_b := categories[2];
  select id into income_category from finance_private.categories where kind = 'income' limit 1;

  data := public.get_savings_workspace(opening_goal);
  if data -> 'transactions' <> '[]'::jsonb or data #>> '{goals,0,opening_baisa}' is distinct from '100000'
    or data #>> '{goals,0,starts_on}' is distinct from starts::text
    or public.get_savings_workspace(opening_zero) #>> '{goals,0,opening_baisa}' is distinct from '0'
    or finance_private.savings_reserved(opening_goal, starts - 1) <> 0
    or finance_private.savings_reserved(opening_goal, starts) <> 100000 then
    raise exception 'Initial reservation must be a dated opening record with no movement';
  end if;
  perform pg_temp.savings_position('100000','600000');
  snapshot := public.get_workspace_setup(true) - 'data_version';
  version := public.get_workspace_setup() ->> 'data_version';
  perform pg_temp.savings_write('create', new_goal, null, jsonb_build_object('name','Later record on opening day','started_on',starts));
  if pg_temp.savings_write('create', new_goal, null, jsonb_build_object('name','Later record on opening day','started_on',starts),
    null, version) is distinct from new_goal then raise exception 'Repeat goal creation failed'; end if;
  perform pg_temp.savings_write('create', later_goal, null, jsonb_build_object('name','Later start','started_on',starts + 4));
  perform pg_temp.savings_write('create', gen_random_uuid(), null,
    jsonb_build_object('name','Duplicate baseline attempt','started_on',starts,'amount_baisa','1'), '22023');
  perform pg_temp.savings_write('create', gen_random_uuid(), null,
    jsonb_build_object('name','Invalid start','started_on',starts - 1), 'P8004');
  data := public.get_savings_workspace(new_goal);
  if data #>> '{goals,0,opening_baisa}' is not null or data #>> '{goals,0,reserved_baisa}' is distinct from '0'
    or data -> 'transactions' <> '[]'::jsonb or (public.get_workspace_setup(true) - 'data_version') is distinct from snapshot then
    raise exception 'A new goal must start at zero and never enter the opening snapshot';
  end if;
  perform pg_temp.savings_write('opening', new_goal, null, '{"amount_baisa":"1"}', 'PT404');
  perform pg_temp.savings_write('create', later_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_allocate','1',starts + 3), 'P8004');

  version := public.get_workspace_setup() ->> 'data_version';
  perform pg_temp.savings_write('create', new_goal, allocation, pg_temp.savings_payload('savings_allocate','50000',starts + 1));
  perform pg_temp.savings_position('150000','550000');
  perform pg_temp.savings_write('create', new_goal, allocation, pg_temp.savings_payload('savings_allocate','50000',starts + 1), null, version);
  perform pg_temp.savings_write('create', new_goal, allocation, pg_temp.savings_payload('savings_allocate','50001',starts + 1), 'PT409', version);
  perform pg_temp.savings_write('create', new_goal, release, pg_temp.savings_payload('savings_release','20000',starts + 3));
  perform pg_temp.savings_position('130000','570000');
  perform pg_temp.savings_write('create', later_goal, gen_random_uuid(), pg_temp.savings_payload('savings_allocate','550000',starts + 4));
  perform pg_temp.savings_position('680000','20000');
  data := public.get_savings_workspace(new_goal);
  -- There is room on day two. The same reservation would leave a later allocation underfunded.
  perform pg_temp.savings_write('create', new_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_allocate','30001',starts + 2), 'P8003');
  perform pg_temp.savings_write('edit', new_goal, allocation, pg_temp.savings_payload('savings_allocate','50000',starts + 5), 'P8001');
  perform pg_temp.savings_write('void', new_goal, allocation, '{}', 'P8001');
  perform pg_temp.savings_write('edit', new_goal, release, pg_temp.savings_payload('savings_release','50001',starts + 3), 'P8001');
  perform pg_temp.savings_write('create', new_goal, gen_random_uuid(), pg_temp.savings_payload('savings_allocate','1.001',starts + 1), '22023');
  perform pg_temp.savings_write('create', new_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_allocate','1',starts + 1) || jsonb_build_object('source_account_id',nizwa), '22023');
  if public.get_savings_workspace(new_goal) is distinct from data then
    raise exception 'Failed savings writes changed balances, history, or version';
  end if;
  perform pg_temp.savings_write('edit', new_goal, release, pg_temp.savings_payload('savings_release','25000',starts + 3));
  perform pg_temp.savings_position('675000','25000');
  perform pg_temp.savings_write('create', new_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_allocate','25000',starts + 6));
  perform pg_temp.savings_position('700000','0');
  perform pg_temp.savings_write('create', new_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_allocate','1',starts + 7), 'P8003');
  version := public.get_workspace_setup() ->> 'data_version';
  begin
    perform public.save_core_account('opening',nizwa,'{"amount_baisa":"999999"}',version);
    raise exception 'Opening account correction should preserve later allocations';
  exception when sqlstate 'P8003' then null;
  end;
  begin
    perform public.save_entrusted_movement('opening',entrusted_opening,null,'{"amount_baisa":"200001"}',version);
    raise exception 'Opening entrusted correction should preserve later allocations';
  exception when sqlstate 'P8003' then null;
  end;
  begin
    perform public.save_principal_movement('opening','payable',payable_opening,null,'{"amount_baisa":"100001"}',version);
    raise exception 'Opening payable correction should preserve later allocations';
  exception when sqlstate 'P8003' then null;
  end;
  perform pg_temp.savings_position('700000','0');
  perform pg_temp.savings_write('archive', new_goal, null, '{}', 'P8002');
  perform pg_temp.savings_write('create', new_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_release','50000',starts + 8));
  perform pg_temp.savings_write('archive', new_goal, null, '{}');
  perform pg_temp.savings_write('create', new_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_allocate','1',starts + 8), 'P8002');
  if public.get_savings_workspace(new_goal) #>> '{goals,0,is_archived}' is distinct from 'true'
    or finance_private.savings_reserved(new_goal, starts + 2) <> 50000 then
    raise exception 'Archiving erased a historical reserve or failed to close the goal';
  end if;

  perform pg_temp.savings_write('create', opening_goal, opening_release, pg_temp.savings_payload('savings_release','10000',starts + 9));
  data := public.get_savings_workspace(opening_goal);
  perform pg_temp.savings_write('opening', opening_goal, null, '{"amount_baisa":"9999"}', 'P8001');
  perform pg_temp.savings_write('opening', opening_goal, null, '{"amount_baisa":"700001"}', 'P5004');
  perform pg_temp.savings_write('opening', opening_goal, null, '{"amount_baisa":"90000"}');
  perform pg_temp.savings_position('630000','70000');
  if public.get_savings_workspace(opening_goal) -> 'transactions' is distinct from data -> 'transactions'
    or public.get_workspace_setup(true) #>> '{totals,allocated}' is distinct from '90000'
    or jsonb_array_length(public.get_workspace_setup(true) -> 'savings') <> 2
    or finance_private.current_financial_position(starts + 2, null) ->> 'allocated_baisa' is distinct from '140000' then
    raise exception 'An opening correction rewrote the ledger or ignored a historical archived reservation';
  end if;

  perform pg_temp.savings_write('create', future_goal, null, jsonb_build_object('name','Scheduled','started_on',today));
  perform pg_temp.savings_write('create', future_goal, scheduled, pg_temp.savings_payload('savings_allocate','1',today + 1));
  if public.get_savings_workspace(future_goal) #>> '{goals,0,reserved_baisa}' is distinct from '0' then
    raise exception 'A future allocation already changed current funds';
  end if;
  perform pg_temp.savings_write('archive', future_goal, null, '{}', 'P8002');
  perform pg_temp.savings_write('void', future_goal, scheduled, '{}');
  perform pg_temp.savings_write('archive', future_goal, null, '{}');
  perform pg_temp.savings_position('630000','70000');

  if exists (select id from finance_private.financial_transactions
    where kind not in ('savings_allocate','savings_release') or source_account_id is not null
      or destination_account_id is not null or category_id is not null or obligation_id is not null) then
    raise exception 'A savings movement affected a cash account or entered an ordinary category';
  end if;
  data := public.get_core_workspace('transaction', release);
  if data #>> '{transactions,0,goal_id}' is distinct from new_goal::text then
    raise exception 'Core history omitted the linked goal';
  end if;

  version := public.get_workspace_setup() ->> 'data_version';
  perform pg_temp.budget_write(last_month, null, '300000');
  data := public.get_budget_workspace(last_month);
  perform pg_temp.budget_write(last_month, null, '300000', null, version);
  perform pg_temp.budget_write(last_month, null, '299999', 'PT409', version);
  if public.get_budget_workspace(last_month) is distinct from data then raise exception 'Unsafe budget retry'; end if;
  perform pg_temp.budget_write(last_month, category_a, '70000');
  perform pg_temp.budget_write(current_month, null, '0');
  perform pg_temp.budget_write(last_month + 1, null, '1', '22023');
  perform pg_temp.budget_write(last_month, income_category, '1', 'PT404');
  perform pg_temp.budget_write(last_month, category_a, '-1', '22023');
  if (select count(*) from finance_private.financial_transactions where kind in ('income','expense')) <> 0
    or public.get_budget_workspace(last_month) #>> '{overall,spent_baisa}' is distinct from '0' then
    raise exception 'Opening records, allocations or a cap affected spending';
  end if;
  perform public.save_core_transaction('create',gen_random_uuid(),jsonb_build_object(
    'kind','transfer','amount_baisa','2000','effective_on',last_month,'description','Internal transfer',
    'source_account_id',nizwa,'destination_account_id',muscat),public.get_workspace_setup() ->> 'data_version');
  perform public.save_principal_movement('create','payable',borrowed,gen_random_uuid(),jsonb_build_object(
    'kind','principal_borrowed','counterparty','Fixture','amount_baisa','2000','account_id',muscat,
    'effective_on',last_month,'description','Borrow principal'),public.get_workspace_setup() ->> 'data_version');
  perform public.save_principal_movement('create','payable',borrowed,gen_random_uuid(),jsonb_build_object(
    'kind','principal_repaid','amount_baisa','2000','account_id',muscat,'effective_on',last_month,
    'description','Repay principal'),public.get_workspace_setup() ->> 'data_version');

  perform pg_temp.expense_write('create', expense_a, nizwa, category_a, '80000', last_month + 1, 'Category overage accepted');
  perform pg_temp.expense_write('create', gen_random_uuid(), nizwa, category_b, '120000', current_month - 1, 'Month-end expense');
  perform pg_temp.expense_write('create', gen_random_uuid(), nizwa, category_b, '10000', current_month, 'Zero cap expense accepted');
  budget := public.get_budget_workspace(last_month, category_a);
  if budget #>> '{overall,spent_baisa}' is distinct from '200000' or budget #>> '{overall,remaining_baisa}' is distinct from '100000'
    or not (budget -> 'categories') @> jsonb_build_array(jsonb_build_object('id',category_a,'spent_baisa','80000','remaining_baisa','-10000'))
    or jsonb_array_length(budget -> 'expenses') <> 1 or budget #>> '{expenses,0,id}' is distinct from expense_a::text
    or public.get_budget_workspace() ->> 'month_start' is distinct from current_month::text
    or public.get_budget_workspace(current_month) #>> '{overall,remaining_baisa}' is distinct from '-10000' then
    raise exception 'Budget periods, independent overages, or traceable expenses do not reconcile';
  end if;
  data := public.get_savings_workspace();
  if data ->> 'available_baisa' is distinct from '0' or data ->> 'allocated_baisa' is distinct from '630000' then
    raise exception 'Later spending should leave reserves intact even with no remaining availability';
  end if;
  perform pg_temp.savings_write('create', later_goal, gen_random_uuid(), pg_temp.savings_payload('savings_allocate','1',today), 'P8003');

  perform pg_temp.expense_write('edit', expense_a, nizwa, category_b, '80000', current_month, 'Corrected category and period');
  budget := public.get_budget_workspace(last_month, category_a);
  if budget #>> '{overall,spent_baisa}' is distinct from '120000' or budget -> 'expenses' <> '[]'::jsonb
    or public.get_budget_workspace(current_month, category_b) #>> '{overall,spent_baisa}' is distinct from '90000' then
    raise exception 'Expense edit failed to reconcile both months and categories';
  end if;
  perform pg_temp.expense_write('void', expense_a, nizwa, category_b, '80000', current_month, 'Voided expense');
  perform pg_temp.expense_write('create', gen_random_uuid(), nizwa, category_b, '1000', today + 1, 'Future expense');
  if public.get_budget_workspace(current_month) #>> '{overall,spent_baisa}' is distinct from '10000'
    or public.get_budget_workspace(following_month) #>> '{overall,spent_baisa}'
      is distinct from (case when following_month = current_month then '10000' else '0' end) then
    raise exception 'Voided or future expenses counted as actual spending';
  end if;
  perform pg_temp.budget_write(last_month, category_a, null);
  if public.get_budget_workspace(last_month) #>> '{overall,limit_baisa}' is distinct from '300000'
    or exists (select 1 from finance_private.budget_category_limits where category_id = category_a) then
    raise exception 'Removing a category cap changed the overall limit or failed';
  end if;
  perform pg_temp.budget_write(last_month, category_b, '125000');
  perform public.save_core_category('archive', category_b, '{}', public.get_workspace_setup() ->> 'data_version');
  if not (public.get_budget_workspace(last_month) -> 'categories') @> jsonb_build_array(jsonb_build_object(
    'id',category_b,'is_archived',true,'spent_baisa','120000','remaining_baisa','5000')) then
    raise exception 'Archiving an expense category erased its budget or historical spending';
  end if;
  perform pg_temp.budget_write(current_month, category_b, '1','P5005');
  perform pg_temp.budget_write(current_month, null, null);
  if public.get_budget_workspace(current_month) #>> '{overall,limit_baisa}' is not null
    or public.get_budget_workspace(current_month) #>> '{overall,spent_baisa}' is distinct from '10000' then
    raise exception 'Removing the overall limit changed spending';
  end if;

  perform set_config('budget_savings_test.release', release::text, true);
  perform set_config('budget_savings_test.scheduled', scheduled::text, true);
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_b))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(setup || jsonb_build_object('opening_date',starts + 1,
    'savings','[]'::jsonb,'obligations','[]'::jsonb), '0');
  if public.get_savings_workspace() -> 'goals' <> '[]'::jsonb
    or public.get_savings_workspace(new_goal) -> 'transactions' <> '[]'::jsonb
    or public.get_budget_workspace(last_month) #>> '{overall,limit_baisa}' is not null
    or exists (select 1 from finance_private.budgets) then raise exception 'Cross-user data was visible'; end if;
  perform pg_temp.savings_write('opening', opening_goal, null, '{"amount_baisa":"1"}','PT404');
  perform pg_temp.savings_write('create', later_goal, gen_random_uuid(), pg_temp.savings_payload('savings_allocate','1',today),'PT404');
  perform pg_temp.budget_write(last_month, category_a, '1','PT404');
  begin
    insert into finance_private.financial_transactions (id, user_id, goal_id, kind, amount_baisa, effective_on, description)
      values (gen_random_uuid(), user_b, later_goal, 'savings_allocate', 1, today, 'Wrong owner');
    raise exception 'Cross-owner savings FK accepted a transaction';
  exception when foreign_key_violation then null;
  end;
  perform pg_temp.budget_write(last_month, null, '10');
  begin
    insert into finance_private.budget_category_limits (user_id, month_start, category_id, limit_baisa)
      values (user_b, last_month, category_a, 1);
    raise exception 'Cross-owner budget category FK accepted a record';
  exception when foreign_key_violation then null;
  end;
  select id into strict nizwa from finance_private.financial_accounts where name = 'Bank Nizwa';
  select id into income_category from finance_private.categories where kind = 'income' limit 1;
  perform public.save_core_transaction('create',funding_income,jsonb_build_object('kind','income',
    'amount_baisa','10000','effective_on',starts + 1,'destination_account_id',nizwa,'category_id',income_category,
    'description','Funded a later allocation'),public.get_workspace_setup() ->> 'data_version');
  perform pg_temp.savings_write('create', isolated_goal, null, jsonb_build_object('name','Funded by income','started_on',starts + 1));
  perform pg_temp.savings_write('create', isolated_goal, gen_random_uuid(),
    pg_temp.savings_payload('savings_allocate','1005000',starts + 2));
  begin
    perform public.save_core_transaction('void',funding_income,'{}',public.get_workspace_setup() ->> 'data_version');
    raise exception 'Voiding income invalidated a later funded allocation';
  exception when sqlstate 'P8003' then null;
  end;
  if public.get_savings_workspace() ->> 'available_baisa' is distinct from '5000' then
    raise exception 'Rejected income correction changed the available funds';
  end if;
  perform set_config('request.jwt.claims', (claims || '{"app_metadata":{"provider":"email"}}'::jsonb
    || jsonb_build_object('sub',user_a))::text, true);
  begin
    perform public.get_budget_workspace(last_month);
    raise exception 'Non-Google budget access succeeded';
  exception when insufficient_privilege then null;
  end;
  perform pg_temp.savings_write('archive', later_goal, null, '{}', '42501', '1');
end;
$$;

set local role anon;
select set_config('request.jwt.claims', '{"role":"anon"}', true);
do $$
begin
  begin
    perform public.get_savings_workspace();
    raise exception 'Anonymous savings read succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_budget_limit(current_date, null, '1', '1');
    raise exception 'Anonymous budget write succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;

reset role;
do $$
begin
  if (select count(*) from finance_private.transaction_revisions
    where transaction_id in (current_setting('budget_savings_test.release')::uuid,
      current_setting('budget_savings_test.scheduled')::uuid)) <> 2 then
    raise exception 'Savings edit and void history did not reconcile';
  end if;
end;
$$;
rollback;
select 'Budgets and savings acceptance checks passed' as result;
