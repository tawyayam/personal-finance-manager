-- Run as the migration role. All fixtures and changes roll back.
begin;

create function pg_temp.search_assert(actual jsonb, expected jsonb, scenario text)
returns void language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception '%: expected %, got %', scenario, expected, actual;
  end if;
end;
$$;

create function pg_temp.search_version()
returns text language sql as $$ select public.get_workspace_setup() ->> 'data_version'; $$;

grant execute on function pg_temp.search_assert(jsonb,jsonb,text), pg_temp.search_version() to authenticated;

do $$
declare
  user_a uuid := gen_random_uuid();
  user_b uuid := gen_random_uuid();
  routine regprocedure;
  revisions regclass := 'finance_private.transaction_revisions'::regclass;
begin
  insert into auth.users(id) values (user_a), (user_b);
  perform set_config('search_test.a', user_a::text, true);
  perform set_config('search_test.b', user_b::text, true);
  foreach routine in array array[
    'public.search_transactions(date,date,text,uuid,text,uuid,text,integer)'::regprocedure,
    'public.get_transaction_history(uuid,integer)'::regprocedure
  ] loop
    if not has_function_privilege('authenticated', routine, 'EXECUTE')
      or has_function_privilege('anon', routine, 'EXECUTE')
      or has_function_privilege('service_role', routine, 'EXECUTE')
      or exists (select 1 from pg_proc p, lateral aclexplode(p.proacl) acl where p.oid = routine and acl.grantee = 0)
      or exists (select 1 from pg_proc where oid = routine and (prosecdef or provolatile <> 's'))
    then raise exception 'Unexpected search grants or mode on %', routine; end if;
  end loop;

  if not (select relrowsecurity from pg_class where oid = revisions)
    or not has_column_privilege('authenticated', revisions, 'previous_values', 'SELECT')
    or not has_column_privilege('authenticated', revisions, 'previous_values', 'INSERT')
    or has_any_column_privilege('authenticated', revisions, 'UPDATE')
    or has_table_privilege('authenticated', revisions, 'DELETE')
    or has_any_column_privilege('anon', revisions, 'SELECT, INSERT, UPDATE')
    or has_any_column_privilege('service_role', revisions, 'SELECT, INSERT, UPDATE')
    or exists (select 1 from pg_attribute a, lateral aclexplode(a.attacl) acl
      where a.attrelid = revisions and acl.grantee = 0)
  then raise exception 'Unexpected revision RLS or grants'; end if;
end;
$$;

set local role authenticated;

do $$
declare
  user_a uuid := current_setting('search_test.a')::uuid;
  user_b uuid := current_setting('search_test.b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  month_start date := date_trunc('month', today::timestamp)::date;
  opening jsonb := jsonb_build_object('opening_date', month_start - 4, 'accounts', '[
    {"name":"Bank Nizwa","account_type":"bank","amount_baisa":"200000"},
    {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}]'::jsonb, 'obligations', '[]'::jsonb, 'savings', '[]'::jsonb);
  cash_account uuid;
  inactive_account uuid;
  category_a uuid := gen_random_uuid();
  income_category uuid;
  other_account uuid;
  other_category uuid;
  foreign_transaction uuid := gen_random_uuid();
  old_expense uuid := gen_random_uuid();
  there_transfer uuid := gen_random_uuid();
  back_transfer uuid := gen_random_uuid();
  future_expense uuid := gen_random_uuid();
  exact_income uuid := gen_random_uuid();
  payable uuid := gen_random_uuid();
  origination uuid := gen_random_uuid();
  result jsonb;
  before_filter text;
  expense jsonb;
  version text;
  first_page jsonb;
  second_page jsonb;
begin
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub',user_b))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(opening, '0');
  perform pg_temp.search_assert(public.search_transactions() -> 'has_transactions', 'false', 'Empty workspace');
  select id into other_account from finance_private.financial_accounts where name = 'Bank Nizwa';
  select id into other_category from finance_private.categories where kind = 'expense' limit 1;
  expense := jsonb_build_object('kind','expense','source_account_id',other_account,'category_id',other_category,
    'amount_baisa','70000','effective_on',month_start,'description','Market 100%_ شراء');
  perform public.save_core_transaction('create', foreign_transaction, expense, pg_temp.search_version());
  perform public.save_core_transaction('edit', foreign_transaction, expense, pg_temp.search_version());

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub',user_a))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(opening, '0');
  select id into cash_account from finance_private.financial_accounts where name = 'Bank Nizwa';
  select id into inactive_account from finance_private.financial_accounts where name = 'Bank Muscat';
  select id into income_category from finance_private.categories where kind = 'income' limit 1;
  perform public.save_core_category('create', category_a, '{"name":"Food","kind":"expense"}', pg_temp.search_version());
  perform public.save_budget_limit(month_start, null, '100000', pg_temp.search_version());
  expense := expense || jsonb_build_object('source_account_id',cash_account,'category_id',category_a,'notes','Original note');
  perform public.save_core_transaction('create', old_expense, expense, pg_temp.search_version());
  perform public.save_core_transaction('create', future_expense,
    expense || jsonb_build_object('effective_on',today + 1,'amount_baisa','65001','description','Market 100xx شراء'), pg_temp.search_version());

  perform pg_temp.search_assert(public.get_dashboard() #> '{position,cash_baisa}', '"130000"', 'Cash before correction');
  perform pg_temp.search_assert(public.get_dashboard() #> '{budget,overall,spent_baisa}', '"70000"', 'Budget before correction');
  perform pg_temp.search_assert(public.get_financial_report('activity',month_start,today) -> 'expense_baisa',
    '"70000"', 'Report before correction');

  result := public.search_transactions(from_on=>month_start, through_on=>today + 1, amount_baisa=>'70000',
    account_key=>cash_account, kind_key=>'expense', category_key=>category_a, description_query=>'markET 100%_ شراء');
  perform pg_temp.search_assert(result -> 'transactions' -> 0 -> 'id', to_jsonb(old_expense), 'Combined owner filters and literal description');
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(result -> 'transactions')), '1', 'One result from combined filters');
  perform pg_temp.search_assert(public.search_transactions(from_on=>month_start) #> '{transactions,0,id}', to_jsonb(old_expense), 'Single start date');
  perform pg_temp.search_assert(public.search_transactions(through_on=>today+1) #> '{transactions,0,id}', to_jsonb(future_expense), 'Single end date');
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(public.search_transactions(month_start,today+1) -> 'transactions')),
    '2', 'Both range endpoints inclusive');
  perform pg_temp.search_assert(public.search_transactions(amount_baisa=>'65001') #> '{transactions,0,id}', to_jsonb(future_expense), 'One-baisa search');
  perform pg_temp.search_assert(public.search_transactions(category_key=>category_a) #> '{transactions,1,id}', to_jsonb(old_expense), 'Category filter');
  perform pg_temp.search_assert(public.search_transactions(description_query=>'%_') #> '{transactions,0,id}', to_jsonb(old_expense), 'Literal punctuation');

  version := pg_temp.search_version();
  perform public.save_core_transaction('edit', old_expense,
    expense || '{"amount_baisa":"65000","description":"Corrected meal","notes":"Updated note"}', version);
  begin
    perform public.save_core_transaction('edit', old_expense, expense, version);
    raise exception 'Stale write accepted';
  exception when sqlstate 'PT409' then null;
  end;
  begin
    perform public.save_core_transaction('edit', old_expense, expense || '{"amount_baisa":"250000"}', pg_temp.search_version());
    raise exception 'Overdrawn correction accepted';
  exception when sqlstate 'PT422' then null;
  end;

  perform pg_temp.search_assert(public.search_transactions(description_query=>'%_') -> 'transactions', '[]', 'Old description disappears');
  perform pg_temp.search_assert(public.search_transactions(amount_baisa=>'70000') -> 'transactions', '[]', 'Old amount disappears');
  perform pg_temp.search_assert(public.search_transactions(amount_baisa=>'65000') #> '{transactions,0,is_corrected}', 'true', 'Corrected badge');
  perform pg_temp.search_assert(public.get_dashboard() #> '{position,cash_baisa}', '"135000"', 'Cash after correction');
  perform pg_temp.search_assert(public.get_dashboard() #> '{budget,overall,spent_baisa}', '"65000"', 'Budget after correction');
  perform pg_temp.search_assert(public.get_financial_report('activity',month_start,today) -> 'expense_baisa',
    '"65000"', 'Report after correction');

  perform public.save_core_account('details', cash_account, '{"name":"Renamed Nizwa","account_type":"bank"}', pg_temp.search_version());
  perform public.save_core_category('rename', category_a, '{"name":"Meals"}', pg_temp.search_version());
  perform public.save_core_category('archive', category_a, '{}', pg_temp.search_version());
  result := public.get_transaction_history(old_expense);
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(result -> 'revisions')), '1', 'Stale edit creates no revision');
  perform pg_temp.search_assert(result #> '{revisions,0,previous_values,amount_baisa}', '"70000"', 'Stored baisa snapshot');
  perform pg_temp.search_assert(result #> '{revisions,0,previous_values,notes}', '"Original note"', 'Stored notes snapshot');
  perform pg_temp.search_assert(result #> '{revisions,0,previous_values,source_account_id}', to_jsonb(cash_account), 'Stored original link');
  perform pg_temp.search_assert(result #> '{revisions,0,current_labels,source_account}', '"Renamed Nizwa"', 'Current name separate');
  perform pg_temp.search_assert(result #> '{revisions,0,current_labels,category}', '"Meals"', 'Current category separate');
  perform pg_temp.search_assert(public.search_transactions(category_key=>category_a) #> '{transactions,1,id}', to_jsonb(old_expense), 'Archived category remains searchable');

  perform public.save_core_transaction('void', old_expense, '{}', pg_temp.search_version());
  result := public.get_transaction_history(old_expense);
  perform pg_temp.search_assert(result #> '{transaction,id}', to_jsonb(old_expense), 'Void keeps the same ID');
  perform pg_temp.search_assert(result #> '{transaction,is_voided}', 'true', 'Void detail status');
  perform pg_temp.search_assert(public.search_transactions(amount_baisa=>'65000') #> '{transactions,0,is_voided}', 'true', 'Void searchable');
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(result -> 'revisions')), '2', 'Edit and void only');
  if not (result -> 'revisions') @> '[{"action":"void","previous_values":{"amount_baisa":"65000","description":"Corrected meal"}}]'::jsonb
    then raise exception 'Void did not preserve last saved values'; end if;
  perform pg_temp.search_assert(public.get_dashboard() #> '{budget,overall,spent_baisa}', '"0"', 'Void removed from actuals');

  perform public.save_core_transaction('create', there_transfer, jsonb_build_object('kind','transfer','description','Transfer there',
    'effective_on',month_start - 2,'amount_baisa','1000','source_account_id',cash_account,'destination_account_id',inactive_account), pg_temp.search_version());
  perform public.save_core_transaction('create', back_transfer, jsonb_build_object('kind','transfer','description','Transfer back',
    'effective_on',month_start - 1,'amount_baisa','1000','source_account_id',inactive_account,'destination_account_id',cash_account), pg_temp.search_version());
  perform public.save_core_account('deactivate', inactive_account, '{}', pg_temp.search_version());
  result := public.search_transactions(account_key=>inactive_account, kind_key=>'transfer');
  perform pg_temp.search_assert(result #> '{transactions,0,id}', to_jsonb(back_transfer), 'Inactive account matches source');
  perform pg_temp.search_assert(result #> '{transactions,1,id}', to_jsonb(there_transfer), 'Inactive account matches destination');

  perform public.save_principal_movement('create','payable',payable,origination,jsonb_build_object('kind','principal_borrowed',
    'amount_baisa','8000','effective_on',month_start,'description','Borrowed','account_id',cash_account,
    'counterparty','Former name','due_on',today + 1),pg_temp.search_version());
  perform public.save_principal_movement('edit','payable',payable,origination,jsonb_build_object('kind','principal_borrowed',
    'amount_baisa','8000','effective_on',month_start,'description','Borrowed','account_id',cash_account,
    'counterparty','Current name','due_on',today + 2),pg_temp.search_version());
  result := public.get_transaction_history(origination);
  perform pg_temp.search_assert(result #> '{revisions,0,previous_values,counterparty}', '"Former name"', 'Previous counterparty snapshot');
  perform pg_temp.search_assert(result #> '{revisions,0,previous_values,due_on}', to_jsonb(today + 1), 'Previous due date snapshot');
  perform pg_temp.search_assert(result #> '{revisions,0,current_labels,obligation}', '"Current name"', 'Separate current counterparty');
  perform pg_temp.search_assert(public.search_transactions(kind_key=>'principal_borrowed') #> '{transactions,0,id}',
    to_jsonb(origination), 'Typed principal filter');
  perform pg_temp.search_assert((public.get_principal_workspace('payable',payable) -> 'transactions' -> 0) -> 'id',
    to_jsonb(origination), 'Linked history keeps transaction ID');

  perform public.save_core_transaction('create', exact_income, jsonb_build_object('kind','income','amount_baisa','9007199254740993',
    'effective_on',month_start,'description','Exact large value','destination_account_id',cash_account,'category_id',income_category), pg_temp.search_version());
  perform pg_temp.search_assert(public.search_transactions(amount_baisa=>'9007199254740992') -> 'transactions', '[]', 'No rounding above JS safe range');
  perform pg_temp.search_assert(public.search_transactions(amount_baisa=>'9007199254740993') #> '{transactions,0,amount_baisa}',
    '"9007199254740993"', 'Exact baisa string above JS safe range');

  for i in 1..52 loop
    perform public.save_core_transaction('create',gen_random_uuid(),jsonb_build_object('kind','income','amount_baisa','1',
      'effective_on',month_start,'description','Pagination target','destination_account_id',cash_account,'category_id',income_category),pg_temp.search_version());
    perform public.save_core_transaction('edit',exact_income,jsonb_build_object('kind','income','amount_baisa','9007199254740993',
      'effective_on',month_start,'description','Revision ' || i,'destination_account_id',cash_account,'category_id',income_category),pg_temp.search_version());
  end loop;

  first_page := public.search_transactions(description_query=>'pagination target',amount_baisa=>'1');
  second_page := public.search_transactions(description_query=>'pagination target',amount_baisa=>'1',page_offset=>50);
  perform pg_temp.search_assert(first_page -> 'has_more','true','Search first page has more');
  perform pg_temp.search_assert(second_page -> 'has_more','false','Search last page has no more');
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(first_page -> 'transactions')),'50','Filters before first-page pagination');
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(second_page -> 'transactions')),'2','Filters before second-page pagination');
  if (first_page #>> '{transactions,49,id}')::uuid <= (second_page #>> '{transactions,0,id}')::uuid
    then raise exception 'Search same-day pages did not keep descending ID order'; end if;

  first_page := public.get_transaction_history(exact_income);
  second_page := public.get_transaction_history(exact_income,50);
  perform pg_temp.search_assert(first_page -> 'has_more','true','Revision first page has more');
  perform pg_temp.search_assert(second_page -> 'has_more','false','Revision last page has no more');
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(first_page -> 'revisions')),'50','Revision first page count');
  perform pg_temp.search_assert(to_jsonb(jsonb_array_length(second_page -> 'revisions')),'2','Revision last page count');
  if (first_page #>> '{revisions,49,id}')::uuid <= (second_page #>> '{revisions,0,id}')::uuid
    then raise exception 'Same-timestamp revision pages did not keep descending ID order'; end if;

  version := pg_temp.search_version();
  perform public.search_transactions();
  perform public.get_transaction_history(exact_income);
  perform pg_temp.search_assert(to_jsonb(pg_temp.search_version()),to_jsonb(version),'Reads do not change workspace version');
  if exists (select 1 from finance_private.transaction_revisions r where r.user_id = user_b)
    then raise exception 'Revision RLS leaked foreign row'; end if;

  begin perform public.get_transaction_history(foreign_transaction);
    raise exception 'Foreign transaction detail exposed';
  exception when sqlstate 'PT404' then null; end;
  begin perform public.get_transaction_history(gen_random_uuid());
    raise exception 'Missing transaction detail had a different result';
  exception when sqlstate 'PT404' then null; end;
  begin perform public.search_transactions(account_key=>other_account);
    raise exception 'Foreign account filter accepted';
  exception when sqlstate 'PT404' then null; end;
  begin perform public.search_transactions(category_key=>other_category);
    raise exception 'Foreign category filter accepted';
  exception when sqlstate 'PT404' then null; end;
  begin perform public.search_transactions(amount_baisa=>'1.001');
    raise exception 'Noninteger baisa filter accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.search_transactions(amount_baisa=>'9223372036854775808');
    raise exception 'Out-of-range baisa filter accepted';
  exception when numeric_value_out_of_range then null; end;
  begin perform public.search_transactions(today+1,today);
    raise exception 'Reversed dates accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.search_transactions(through_on=>'infinity'::date);
    raise exception 'Infinite date accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.search_transactions(page_offset=>-1);
    raise exception 'Negative page accepted';
  exception when invalid_parameter_value then null; end;

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub',user_b))::text, true);
  perform pg_temp.search_assert(public.search_transactions() #> '{transactions,0,id}',to_jsonb(foreign_transaction),'Independent workspace search');
  perform pg_temp.search_assert(public.get_transaction_history(foreign_transaction) #> '{transaction,id}',
    to_jsonb(foreign_transaction),'Second workspace own revision read');
  begin perform public.get_transaction_history(exact_income);
    raise exception 'Reverse cross-owner detail exposed';
  exception when sqlstate 'PT404' then null; end;

  perform set_config('request.jwt.claims', jsonb_build_object('sub',user_a,'role','authenticated',
    'app_metadata',jsonb_build_object('provider','email'),'user_metadata',jsonb_build_object('provider','google'))::text, true);
  begin perform public.search_transactions();
    raise exception 'Non-Google search succeeded';
  exception when insufficient_privilege then null; end;
  begin perform public.get_transaction_history(exact_income);
    raise exception 'Non-Google history succeeded';
  exception when insufficient_privilege then null; end;
  if exists (select 1 from finance_private.transaction_revisions)
    then raise exception 'Revision RLS admitted a non-Google session'; end if;
end;
$$;

set local role anon;
do $$
begin
  begin perform public.search_transactions();
    raise exception 'Anonymous search succeeded';
  exception when insufficient_privilege then null; end;
  begin perform public.get_transaction_history(gen_random_uuid());
    raise exception 'Anonymous history succeeded';
  exception when insufficient_privilege then null; end;
end;
$$;
select 'Transaction search and revision history acceptance checks passed' as result;
rollback;
