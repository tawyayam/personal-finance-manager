-- Run as the migration role. All fixtures and financial writes roll back.
begin;

create function pg_temp.report_assert(actual jsonb, expected jsonb, scenario text)
returns void language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception '%: expected %, got %', scenario, expected, actual;
  end if;
end;
$$;

create function pg_temp.report_version()
returns text language sql as $$ select public.get_workspace_setup() ->> 'data_version'; $$;

grant execute on function pg_temp.report_assert(jsonb,jsonb,text), pg_temp.report_version() to authenticated;

do $$
declare
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  later_user uuid := gen_random_uuid();
  routine regprocedure;
begin
  insert into auth.users(id) values (a), (b), (later_user);
  perform set_config('report_test.a', a::text, true);
  perform set_config('report_test.b', b::text, true);
  perform set_config('report_test.later', later_user::text, true);
  foreach routine in array array[
    'public.get_dashboard()'::regprocedure,
    'public.get_financial_report(text,date,date,uuid,uuid,date,integer)'::regprocedure,
    'finance_private.ordinary_activity(date,date)'::regprocedure,
    'finance_private.budget_summary(date,date,uuid)'::regprocedure
  ] loop
    if not has_function_privilege('authenticated', routine, 'EXECUTE')
      or has_function_privilege('anon', routine, 'EXECUTE')
      or has_function_privilege('service_role', routine, 'EXECUTE')
      or exists (select 1 from pg_catalog.pg_proc p, lateral aclexplode(p.proacl) acl where p.oid = routine and acl.grantee = 0)
      or exists (select 1 from pg_catalog.pg_proc p where p.oid = routine and (p.prosecdef or p.provolatile <> 's'))
    then raise exception 'Unexpected report grants or mode on %', routine; end if;
  end loop;
end;
$$;

set local role authenticated;
do $$
declare
  user_a uuid := current_setting('report_test.a')::uuid;
  user_b uuid := current_setting('report_test.b')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  today date := (statement_timestamp() at time zone 'Asia/Muscat')::date;
  this_month date := date_trunc('month', today::timestamp)::date;
  last_month date := (this_month - interval '1 month')::date;
  opening date := last_month - 8;
  activity_day date := last_month + 5;
  account_a uuid;
  account_b uuid;
  second_muscat uuid;
  second_nizwa uuid;
  category_a uuid;
  category_b uuid;
  income_category uuid;
  entrusted_id uuid;
  lent_id uuid;
  owed_id uuid;
  new_goal uuid := gen_random_uuid();
  old_expense uuid := gen_random_uuid();
  voided_expense uuid := gen_random_uuid();
  future_expense uuid := gen_random_uuid();
  exact_account uuid := gen_random_uuid();
  movement jsonb;
  ordinary_expense jsonb;
  dashboard jsonb;
  result jsonb;
  position jsonb;
  budget jsonb;
  original_version text;
begin
  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_a))::text, true);
  perform public.ensure_profile();
  begin
    perform public.get_dashboard();
    raise exception 'Dashboard should require a finalized workspace';
  exception when sqlstate 'P5002' then null;
  end;
  perform public.finalize_workspace_setup(
    jsonb_build_object('opening_date', opening) || '{
      "accounts":[{"name":"Bank Nizwa","account_type":"bank","amount_baisa":"1000000"},
        {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}],
      "obligations":[{"kind":"entrusted","counterparty":"Opening owner","amount_baisa":"200000","account_index":1},
        {"kind":"receivable","counterparty":"Opening debtor","amount_baisa":"150000"},
        {"kind":"payable","counterparty":"Opening creditor","amount_baisa":"100000"}],
      "savings":[{"name":"Opening reservation","amount_baisa":"100000"}]
    }', '0');

  select a.id into strict account_a from finance_private.financial_accounts a where a.name = 'Bank Nizwa';
  select a.id into strict account_b from finance_private.financial_accounts a where a.name = 'Bank Muscat';
  select c.id into category_a from finance_private.categories c where c.kind = 'expense' order by c.id limit 1;
  select c.id into category_b from finance_private.categories c where c.kind = 'expense' order by c.id limit 1 offset 1;
  select c.id into income_category from finance_private.categories c where c.kind = 'income' order by c.id limit 1;
  select o.id into strict entrusted_id from finance_private.obligations o where o.kind = 'entrusted';
  select o.id into strict lent_id from finance_private.obligations o where o.kind = 'receivable';
  select o.id into strict owed_id from finance_private.obligations o where o.kind = 'payable';

  position := '{"cash_baisa":"1000000","receivables_baisa":"150000","assets_baisa":"1150000","net_baisa":"850000",
    "available_baisa":"600000","entrusted_baisa":"200000","payables_baisa":"100000","allocated_baisa":"100000"}';
  dashboard := public.get_dashboard();
  perform pg_temp.report_assert(dashboard -> 'position', position, 'Dashboard opening example');
  result := public.get_financial_report('position', through_on => opening);
  perform pg_temp.report_assert(result -> 'position', position, 'Report opening example');
  perform pg_temp.report_assert(dashboard -> 'recent', '[]', 'Opening records do not create recent movements');
  perform pg_temp.report_assert(dashboard -> 'income_baisa', '"0"', 'Opening position is not income');
  perform pg_temp.report_assert(dashboard #> '{budget,overall,spent_baisa}', '"0"', 'Opening position is not budget spending');
  perform pg_temp.report_assert(public.get_financial_report('position', through_on => opening - 1) -> 'status',
    '"unavailable"', 'Before opening has no financial position');
  perform pg_temp.report_assert(public.get_financial_report('position', through_on => today + 1) -> 'status',
    '"unavailable"', 'Future as-of date has no actual position');

  movement := jsonb_build_object('effective_on', activity_day, 'description', 'Same-day activity');
  perform public.save_core_transaction('create', gen_random_uuid(), movement || jsonb_build_object(
    'kind','income','amount_baisa','80000','destination_account_id',account_a,'category_id',income_category), pg_temp.report_version());
  ordinary_expense := movement || jsonb_build_object('kind','expense','source_account_id',account_a);
  perform public.save_core_transaction('create', old_expense, ordinary_expense || jsonb_build_object(
    'amount_baisa','50000','category_id',category_a), pg_temp.report_version());
  perform public.save_entrusted_movement('create', entrusted_id, gen_random_uuid(), movement || jsonb_build_object(
    'kind','transfer','amount_baisa','60000','source_account_id',account_a,'destination_account_id',account_b), pg_temp.report_version());
  perform public.save_entrusted_movement('create', entrusted_id, gen_random_uuid(), movement || jsonb_build_object(
    'kind','entrusted_return','amount_baisa','40000','source_account_id',account_a), pg_temp.report_version());
  perform public.save_principal_movement('create','receivable',lent_id,gen_random_uuid(),movement || jsonb_build_object(
    'kind','principal_collected','amount_baisa','30000','account_id',account_a), pg_temp.report_version());
  perform public.save_principal_movement('create','payable',owed_id,gen_random_uuid(),movement || jsonb_build_object(
    'kind','principal_repaid','amount_baisa','20000','account_id',account_a), pg_temp.report_version());
  perform public.save_savings_goal('create',new_goal,jsonb_build_object('name','Later reservation','started_on',opening),pg_temp.report_version());
  perform public.save_savings_movement('create',new_goal,gen_random_uuid(),movement ||
    '{"kind":"savings_allocate","amount_baisa":"50000"}',pg_temp.report_version());
  perform public.save_savings_movement('create',new_goal,gen_random_uuid(),movement || jsonb_build_object(
    'kind','savings_release','amount_baisa','50000','effective_on',this_month),pg_temp.report_version());
  perform public.save_savings_goal('archive',new_goal,'{}',pg_temp.report_version());

  perform public.save_core_transaction('create',gen_random_uuid(),ordinary_expense || jsonb_build_object(
    'amount_baisa','10000','category_id',category_b,'effective_on',this_month),pg_temp.report_version());
  perform public.save_core_transaction('create',future_expense,ordinary_expense || jsonb_build_object(
    'amount_baisa','4000','category_id',category_b,'effective_on',today + 1),pg_temp.report_version());
  perform public.save_core_transaction('create',voided_expense,ordinary_expense || jsonb_build_object(
    'amount_baisa','6000','category_id',category_b,'effective_on',today),pg_temp.report_version());
  perform public.save_core_transaction('void',voided_expense,'{}',pg_temp.report_version());

  perform public.save_budget_limit(last_month,null,'100000',pg_temp.report_version());
  perform public.save_budget_limit(last_month,category_a,'30000',pg_temp.report_version());
  perform public.save_budget_limit(this_month,category_b,'20000',pg_temp.report_version());
  dashboard := public.get_dashboard();
  if dashboard #> '{budget,overall,limit_baisa}' is distinct from 'null'::jsonb
    or not (dashboard #> '{budget,categories}') @> jsonb_build_array(jsonb_build_object(
      'id',category_b,'remaining_baisa','10000'))
  then raise exception 'Dashboard lost the category-only budget'; end if;
  perform public.save_budget_limit(this_month,null,'0',pg_temp.report_version());

  result := public.get_financial_report('position', through_on => activity_day);
  perform pg_temp.report_assert(result -> 'position', '{"cash_baisa":"1000000","receivables_baisa":"120000",
    "assets_baisa":"1120000","net_baisa":"880000","available_baisa":"610000","entrusted_baisa":"160000",
    "payables_baisa":"80000","allocated_baisa":"150000"}', 'Historical position uses historical obligations and reservations');
  if not (result -> 'accounts') @> jsonb_build_array(
      jsonb_build_object('id', account_a, 'current_baisa', '940000'), jsonb_build_object('id', account_b, 'current_baisa', '60000'))
    or not (result -> 'obligations') @> jsonb_build_array(
      jsonb_build_object('id', entrusted_id, 'amount_baisa', '160000'),
      jsonb_build_object('id', lent_id, 'amount_baisa', '120000'), jsonb_build_object('id', owed_id, 'amount_baisa', '80000'))
    or not (result -> 'savings') @> jsonb_build_array(jsonb_build_object('id', new_goal, 'amount_baisa', '50000'))
  then raise exception 'Historical detail rows do not reconcile'; end if;
  perform pg_temp.report_assert(public.get_financial_report('position',through_on=>opening) -> 'position', position,
    'A same-start-date new goal has no opening reservation');

  dashboard := public.get_dashboard();
  perform pg_temp.report_assert(dashboard -> 'position', public.get_financial_report('position') -> 'position', 'Current views agree');
  perform pg_temp.report_assert(dashboard #> '{position,available_baisa}', '"650000"', 'Current funds exclude full payable and current reserves');
  perform pg_temp.report_assert(dashboard #> '{position,allocated_baisa}', '"100000"', 'Archived goal is zero today');
  perform pg_temp.report_assert(dashboard #> '{budget,overall,spent_baisa}', '"10000"', 'Future and voided expenses do not count as actuals');
  perform pg_temp.report_assert(dashboard #> '{budget,overall,remaining_baisa}', '"-10000"', 'Zero cap is an overage');
  if jsonb_array_length(dashboard -> 'recent') <> 5 or exists (
    select 1 from jsonb_array_elements(dashboard -> 'recent') r
    where (r ->> 'effective_on')::date > today or (r ->> 'id')::uuid in (future_expense,voided_expense)
  ) then raise exception 'Recent count, cutoff or void guard failed'; end if;

  result := public.get_financial_report('accounts',activity_day + 1, this_month, account_a);
  perform pg_temp.report_assert(result -> 'balances', jsonb_build_array(
    jsonb_build_object('effective_on',this_month,'amount_baisa','930000'),
    jsonb_build_object('effective_on',activity_day + 1,'amount_baisa','940000')
  ), 'Account range includes both closing boundaries with carry-forward');
  result := public.get_financial_report('accounts',activity_day + 1,activity_day + 1,account_b);
  perform pg_temp.report_assert(result -> 'balances', jsonb_build_array(
    jsonb_build_object('effective_on',activity_day + 1,'amount_baisa','60000')
  ), 'Single-day no-movement report uses the previous close once');

  result := public.get_financial_report('activity',activity_day,this_month);
  perform pg_temp.report_assert(result -> 'income_baisa','"80000"','Inclusive ordinary income');
  perform pg_temp.report_assert(result -> 'expense_baisa','"60000"','Only ordinary expenses inside inclusive range');
  perform pg_temp.report_assert(result #> '{months,0,partial}','true','Partial month is labeled');
  perform pg_temp.report_assert(result #> '{months,1,expense_baisa}','"10000"','Gregorian month boundary');
  result := public.get_financial_report('activity',activity_day,this_month,category_key=>category_a);
  perform pg_temp.report_assert(result -> 'expense_baisa','"50000"','Category filter');
  perform pg_temp.report_assert(result -> 'income_baisa','"0"','Category filter applies to comparison and period totals');
  result := public.get_financial_report('activity',activity_day,this_month,page_offset=>1);
  perform pg_temp.report_assert(result #> '{months,0,expense_baisa}','"10000"','Monthly pagination retains dated rows');
  perform pg_temp.report_assert(result -> 'monthly_scale_baisa','"80000"','Monthly comparison scale spans all pages');
  perform pg_temp.report_assert(result -> 'expense_baisa','"60000"','Monthly pagination preserves complete range totals');

  result := public.get_financial_report('budget',month_key=>last_month);
  budget := public.get_budget_workspace(last_month);
  perform pg_temp.report_assert(result -> 'budget',budget - array['expenses','has_more','data_version','today'],
    'Budget report reuses monthly budget calculation');
  perform pg_temp.report_assert(result #> '{budget,overall,remaining_baisa}','"50000"','Overall limit remains in budget');
  if not (result #> '{budget,categories}') @> jsonb_build_array(jsonb_build_object(
    'id',category_a,'spent_baisa','50000','remaining_baisa','-20000')) then raise exception 'Category overage is independent'; end if;

  perform public.save_core_transaction('edit',old_expense,ordinary_expense || jsonb_build_object(
    'amount_baisa','45000','category_id',category_b,'effective_on',this_month),pg_temp.report_version());
  perform public.save_core_category('archive',category_b,'{}',pg_temp.report_version());
  result := public.get_financial_report('position',through_on=>activity_day);
  perform pg_temp.report_assert(result #> '{position,cash_baisa}','"1050000"','Historical cash updates on a backdated correction');
  perform pg_temp.report_assert(result #> '{position,available_baisa}','"660000"','Historical availability after correction');
  perform pg_temp.report_assert(public.get_financial_report('budget',month_key=>last_month) #> '{budget,overall,spent_baisa}',
    '"0"','Correction updates prior budget');
  result := public.get_financial_report('activity',activity_day,today);
  perform pg_temp.report_assert(result #> '{months,0,expense_baisa}','"0"','Correction updates the historical period');
  perform pg_temp.report_assert(result #> '{months,1,expense_baisa}','"55000"','Correction updates the destination period');
  if not (result -> 'breakdown') @> jsonb_build_array(jsonb_build_object('id',category_b,'amount_baisa','55000'))
    then raise exception 'Archived category lost corrected historical activity'; end if;
  perform pg_temp.report_assert(public.get_dashboard() #> '{budget,overall,spent_baisa}','"55000"','Dashboard agrees after correction');
  perform public.save_core_transaction('void',old_expense,'{}',pg_temp.report_version());
  perform pg_temp.report_assert(public.get_dashboard() #> '{budget,overall,spent_baisa}','"10000"','Voiding updates dashboard and report');
  perform pg_temp.report_assert(public.get_financial_report('activity',activity_day,today) -> 'expense_baisa',
    '"10000"','Voiding updates period actuals');

  perform public.save_core_account('create',exact_account,jsonb_build_object('name','Exact string fixture',
    'account_type','bank','opening_date',this_month,'amount_baisa','9007199254740993'),pg_temp.report_version());
  result := public.get_financial_report('accounts',this_month,today,exact_account);
  perform pg_temp.report_assert(result #> '{balances,0,amount_baisa}','"9007199254740993"','RPC retains baisa beyond JS safe integer');
  dashboard := public.get_dashboard();
  perform pg_temp.report_assert(
    (select a.item -> 'current_baisa' from jsonb_array_elements(dashboard -> 'active_accounts') a(item)
     where a.item ->> 'id' = exact_account::text),
    public.get_core_workspace('account',exact_account) #> '{accounts,0,current_baisa}',
    'Dashboard active account retains exact Accounts balance');
  if (public.get_financial_report('position',through_on=>last_month) -> 'accounts') @>
    jsonb_build_array(jsonb_build_object('id',exact_account)) then raise exception 'Account included before opening'; end if;

  original_version := pg_temp.report_version();
  perform public.get_dashboard();
  perform public.get_financial_report('position');
  perform public.get_financial_report('activity');
  perform public.get_financial_report('accounts');
  perform public.get_financial_report('budget');
  if pg_temp.report_version() is distinct from original_version then raise exception 'A reporting read changed the workspace version'; end if;

  begin
    perform public.get_financial_report('activity', today, today - 1);
    raise exception 'Reversed dates accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.get_financial_report('budget',month_key=>this_month + 1);
    raise exception 'Non-month-start accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.get_financial_report('position',through_on=>'infinity');
    raise exception 'Infinite date accepted';
  exception when invalid_parameter_value then null;
  end;
  result := public.get_financial_report('activity',opening - 1,today + 1);
  perform pg_temp.report_assert(result -> 'from_on',to_jsonb(opening),'Range starts no earlier than workspace opening');
  perform pg_temp.report_assert(result -> 'through_on',to_jsonb(today),'Range caps actuals at today');

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub', user_b))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(jsonb_build_object('opening_date', this_month) || '{
    "accounts":[{"name":"Bank Nizwa","account_type":"bank","amount_baisa":"0"},
      {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}],"obligations":[],"savings":[]}', '0');
  perform pg_temp.report_assert(public.get_dashboard() #> '{position,cash_baisa}','"0"','Second workspace with zero balances');
  perform pg_temp.report_assert(public.get_dashboard() -> 'recent','[]','Second workspace sees no first-user activity');
  perform pg_temp.report_assert(public.get_financial_report('position',through_on=>opening) -> 'status',
    '"unavailable"','Second workspace respects its own opening date');
  begin
    perform public.get_financial_report('accounts',account_key=>account_a);
    raise exception 'Foreign account accepted';
  exception when sqlstate 'PT404' then null;
  end;
  begin
    perform public.get_financial_report('activity',category_key=>category_a);
    raise exception 'Foreign category accepted';
  exception when sqlstate 'PT404' then null;
  end;

  select a.id into strict second_muscat from finance_private.financial_accounts a where a.name = 'Bank Muscat';
  select a.id into strict second_nizwa from finance_private.financial_accounts a where a.name = 'Bank Nizwa';
  perform public.save_core_account('deactivate',second_muscat,'{}',pg_temp.report_version());
  perform pg_temp.report_assert(
    public.get_dashboard() -> 'active_accounts',
    jsonb_build_array(jsonb_build_object('id',second_nizwa,'name','Bank Nizwa','current_baisa','0')),
    'Dashboard returns only the current owner’s active accounts');
  perform public.save_core_account('deactivate',second_nizwa,'{}',pg_temp.report_version());
  perform pg_temp.report_assert(public.get_dashboard() -> 'active_accounts','[]','No active accounts yields an empty array');

  perform set_config('request.jwt.claims',
    (claims || jsonb_build_object('sub',current_setting('report_test.later')::uuid))::text, true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(jsonb_build_object('opening_date', today + 1) || '{
    "accounts":[{"name":"Bank Nizwa","account_type":"bank","amount_baisa":"1000"},
      {"name":"Bank Muscat","account_type":"bank","amount_baisa":"0"}],"obligations":[],"savings":[]}', '0');
  perform pg_temp.report_assert(public.get_dashboard() -> 'status','"unavailable"','Dashboard marks a future opening unavailable');
  perform pg_temp.report_assert(public.get_financial_report('position') -> 'status','"unavailable"',
    'Dashboard and financial position agree before opening');
  perform pg_temp.report_assert(public.get_financial_report('activity',through_on=>today+1) -> 'status','"unavailable"',
    'A future opening yields no activity even when the requested range reaches it');
  perform pg_temp.report_assert(public.get_financial_report('accounts',through_on=>today+1) -> 'status','"unavailable"',
    'A future opening yields no account history even when the requested range reaches it');

  perform set_config('request.jwt.claims', (claims || jsonb_build_object('sub',user_a,'app_metadata','{"provider":"email"}'::jsonb))::text, true);
  begin
    perform public.get_dashboard();
    raise exception 'Non-Google dashboard read succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.get_financial_report('position');
    raise exception 'Non-Google report read succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;

set local role anon;
do $$
begin
  begin
    perform public.get_dashboard();
    raise exception 'Anonymous dashboard read succeeded';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.get_financial_report('position');
    raise exception 'Anonymous report read succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;

rollback;
