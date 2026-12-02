-- Run as the migration role. Test workspaces, trigger, and all changes roll back.
begin;

create function pg_temp.assert_backup(condition boolean, scenario text)
returns void language plpgsql as $$
begin
  if condition is distinct from true then raise exception '%', scenario; end if;
end;
$$;

create function pg_temp.fail_backup_insert()
returns trigger language plpgsql as $$
begin
  if new.description = 'injected restore write failure' then
    if current_user <> 'finance_restore_writer' or not row_security_active('finance_private.financial_transactions') then
      raise exception 'Write ran outside the restricted restore role';
    end if;
    raise exception 'Injected failure after deletes and parent inserts' using errcode = 'P1101';
  end if;
  return new;
end;
$$;

create trigger fail_backup_insert before insert on finance_private.financial_transactions
  for each row execute function pg_temp.fail_backup_insert();

create function pg_temp.backup_version()
returns text language sql as $$ select public.get_workspace_setup() ->> 'data_version'; $$;
grant execute on function pg_temp.assert_backup(boolean,text), pg_temp.backup_version() to authenticated;

do $$
declare
  a uuid := gen_random_uuid();
  b uuid := gen_random_uuid();
  fresh uuid := gen_random_uuid();
  worker oid := (select oid from pg_roles where rolname = 'finance_restore_writer');
  relation regclass;
  routine regprocedure;
begin
  insert into auth.users(id) values (a), (b), (fresh);
  perform set_config('backup_test.a', a::text, true);
  perform set_config('backup_test.b', b::text, true);
  perform set_config('backup_test.fresh', fresh::text, true);

  perform pg_temp.assert_backup((select not (rolcanlogin or rolbypassrls or rolsuper or rolcreaterole or rolcreatedb or rolinherit)
    from pg_roles where oid = worker), 'The restore role must have no elevated role attributes');
  perform pg_temp.assert_backup(not exists (select 1 from pg_auth_members where member = worker)
    and not pg_has_role('authenticated', worker, 'MEMBER') and not pg_has_role('anon', worker, 'MEMBER')
    and not pg_has_role('service_role', worker, 'MEMBER'), 'Unexpected restore-role membership');
  perform pg_temp.assert_backup(not has_schema_privilege('finance_restore_writer','finance_private','CREATE'),
    'Restore role can create objects');
  perform pg_temp.assert_backup((select proowner = worker and prosecdef and 'search_path=""' = any(proconfig)
    from pg_proc where oid = 'finance_private.replace_workspace_backup(jsonb,text,text,boolean)'::regprocedure),
    'Wrong restore worker owner, privilege mode or search path');

  for relation in
    select c.oid::regclass from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'finance_private' and c.relkind = 'r'
  loop
    perform pg_temp.assert_backup((select relrowsecurity and relowner <> worker from pg_class where oid = relation),
      'Restore writer owns a table or RLS is disabled');
    perform pg_temp.assert_backup(not has_table_privilege('authenticated',relation,'TRUNCATE')
      and has_table_privilege('authenticated',relation,'DELETE') = (relation = 'finance_private.budget_category_limits'::regclass),
      'Ordinary write permissions changed');
  end loop;
  perform pg_temp.assert_backup(not has_column_privilege('authenticated','finance_private.transaction_revisions','changed_at','INSERT')
     and not has_column_privilege('authenticated','finance_private.financial_accounts','created_at','INSERT')
     and not has_table_privilege('finance_restore_writer','finance_private.profiles','INSERT,DELETE'),
     'Unexpected historical or profile modification grants');

  foreach routine in array array[
    'public.export_workspace_backup()'::regprocedure,
    'public.preview_workspace_backup(jsonb)'::regprocedure,
    'public.restore_workspace_backup(jsonb,text,text,boolean)'::regprocedure
  ] loop
    perform pg_temp.assert_backup((select not prosecdef from pg_proc where oid = routine)
      and has_function_privilege('authenticated',routine,'EXECUTE')
      and not has_function_privilege('anon',routine,'EXECUTE')
      and not has_function_privilege('service_role',routine,'EXECUTE')
      and not exists (select 1 from pg_proc p, lateral aclexplode(p.proacl) acl where p.oid = routine and acl.grantee = 0),
      'Unexpected exposed RPC privileges');
  end loop;
end;
$$;

set local role authenticated;
do $$
declare
  a uuid := current_setting('backup_test.a')::uuid;
  b uuid := current_setting('backup_test.b')::uuid;
  fresh uuid := current_setting('backup_test.fresh')::uuid;
  claims jsonb := '{"role":"authenticated","is_anonymous":false,"app_metadata":{"provider":"google"},"amr":[{"method":"oauth"}]}';
  today date := (now() at time zone 'Asia/Muscat')::date;
  opening date := today - 5;
  month_start date := date_trunc('month',today::timestamp)::date;
  opening_payload jsonb := jsonb_build_object('opening_date',opening) || '{
    "accounts":[{"name":"Bank Nizwa","account_type":"bank","amount_baisa":"9000"},
                {"name":"Bank Muscat","account_type":"bank","amount_baisa":"1000"}],
    "obligations":[{"kind":"entrusted","counterparty":"أمانة","amount_baisa":"1000","account_index":1},
                   {"kind":"receivable","counterparty":"قرض","amount_baisa":"1200"},
                   {"kind":"payable","counterparty":"دين","amount_baisa":"1000"}],
    "savings":[{"name":"مخصص افتتاحي","amount_baisa":"2000"}]
  }';
  a_account uuid;
  possibly_inactive uuid;
  b_account uuid;
  expense_category uuid;
  income_category uuid;
  originating uuid := gen_random_uuid();
  corrected uuid := gen_random_uuid();
  voided uuid := gen_random_uuid();
  goal uuid := gen_random_uuid();
  third_account uuid := gen_random_uuid();
  expense jsonb;
  movement jsonb;
  backup jsonb;
  changed jsonb;
  incoming jsonb;
  preview jsonb;
  result jsonb;
  history jsonb;
  report jsonb;
  dashboard jsonb;
  stale_version text;
  current_version text;
  collection text;
  invalid jsonb;
begin
  perform set_config('request.jwt.claims',(claims || jsonb_build_object('sub',b))::text,true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(opening_payload,'0');
  select id into b_account from finance_private.financial_accounts where name = 'Bank Nizwa';

  perform set_config('request.jwt.claims',(claims || jsonb_build_object('sub',a))::text,true);
  perform public.ensure_profile();
  perform public.finalize_workspace_setup(opening_payload,'0');
  select id into a_account from finance_private.financial_accounts where name = 'Bank Nizwa';
  select id into possibly_inactive from finance_private.financial_accounts where name = 'Bank Muscat';
  select id into expense_category from finance_private.categories where kind = 'expense' limit 1;
  select id into income_category from finance_private.categories where kind = 'income' limit 1;

  perform public.save_core_account('create',third_account,jsonb_build_object(
    'name','حساب سابق','account_type','cash','opening_date',opening,'amount_baisa','0'),pg_temp.backup_version());
  perform public.save_core_account('deactivate',third_account,'{}',pg_temp.backup_version());
  perform public.save_budget_limit(month_start,null,'0',pg_temp.backup_version());
  perform public.save_budget_limit(month_start,expense_category,'1000',pg_temp.backup_version());
  perform public.save_savings_goal('create',goal,jsonb_build_object('name','مخصص جديد','started_on',opening),pg_temp.backup_version());
  movement := jsonb_build_object('effective_on',today - 2,'description','معاملة');
  perform public.save_savings_movement('create',goal,gen_random_uuid(),movement ||
    '{"kind":"savings_allocate","amount_baisa":"2000"}',pg_temp.backup_version());
  expense := movement || jsonb_build_object('kind','expense','source_account_id',a_account,'category_id',expense_category);

  -- Ordinary backdated spending may leave a previously valid allocation underfunded.
  perform public.save_core_transaction('create',corrected,expense || '{"amount_baisa":"1"}',pg_temp.backup_version());
  perform public.save_core_transaction('edit',corrected,expense || '{"amount_baisa":"2"}',pg_temp.backup_version());
  perform public.save_core_transaction('create',gen_random_uuid(),expense || '{"amount_baisa":"6500"}',pg_temp.backup_version());
  perform public.save_core_transaction('create',voided, expense || jsonb_build_object('amount_baisa','10','effective_on',today + 2),
    pg_temp.backup_version());
  perform public.save_core_transaction('void',voided,'{}',pg_temp.backup_version());
  perform public.save_core_transaction('create',gen_random_uuid(),movement || jsonb_build_object('kind','income',
    'amount_baisa','9007199254740993','effective_on',today + 1,'destination_account_id',possibly_inactive,'category_id',income_category),
    pg_temp.backup_version());
  perform public.save_principal_movement('create','payable',originating,gen_random_uuid(),movement || jsonb_build_object(
    'kind','principal_borrowed','amount_baisa','10','account_id',a_account,'counterparty','مقرض'),pg_temp.backup_version());
  perform public.save_core_category('archive',expense_category,'{}',pg_temp.backup_version());

  backup := public.export_workspace_backup();
  perform pg_temp.assert_backup(backup ->> 'format_version' = '1' and backup ->> 'opening_date' = opening::text,
    'Backup version or opening date missing');
  foreach collection in array array['financial_accounts','categories','obligations','savings_goals','budgets',
      'budget_category_limits','financial_transactions','transaction_revisions'] loop
    perform pg_temp.assert_backup(jsonb_array_length(backup -> collection) > 0, 'Missing expected ' || collection);
  end loop;
  perform pg_temp.assert_backup(not backup ? 'data_version' and backup::text not like '%"user_id"%' and
    backup::text not like '%' || b_account::text || '%' and backup::text like '%"9007199254740993"%',
    'Owner metadata, cross-workspace row, or lost integer precision');
  history := public.get_transaction_history(corrected) -> 'revisions';
  report := public.get_financial_report('position',through_on => today - 2) -> 'position';
  dashboard := public.get_dashboard() - 'data_version';
  perform pg_temp.assert_backup(report ->> 'available_baisa' = '0', 'Fixture must exercise underfunded savings');

  preview := public.preview_workspace_backup(backup);
  stale_version := preview ->> 'workspace_version';
  result := public.restore_workspace_backup(backup,stale_version,preview ->> 'digest',true);
  perform pg_temp.assert_backup(result ->> 'already_restored' = 'true' and pg_temp.backup_version() = stale_version,
    'Identical current backup must be a no-op');
  incoming := jsonb_set(backup, '{financial_accounts,0,created_at}',
    to_jsonb(replace(backup #>> '{financial_accounts,0,created_at}', '+00:00', 'Z')));
  incoming := jsonb_set(incoming, '{transaction_revisions}', (
    select jsonb_agg(revision order by position desc)
    from jsonb_array_elements(incoming -> 'transaction_revisions') with ordinality rows(revision, position)
  ));
  perform pg_temp.assert_backup(public.preview_workspace_backup(incoming) ->> 'digest' = preview ->> 'digest',
    'Equivalent account timestamps or collection order changed the preview binding');
  begin
    perform public.restore_workspace_backup(backup,stale_version,preview ->> 'digest',false);
    raise exception 'A missing confirmation was accepted';
  exception when sqlstate 'PT422' then null; end;
  perform public.save_core_account('details',a_account,'{"name":"اسم بعد المعاينة","account_type":"bank"}',stale_version);
  changed := public.export_workspace_backup();
  current_version := pg_temp.backup_version();
  begin
    perform public.restore_workspace_backup(backup,stale_version,preview ->> 'digest',true);
    raise exception 'A stale and different replacement was accepted';
  exception when sqlstate 'PT409' then null; end;
  begin
    perform public.restore_workspace_backup(backup,current_version,preview ->> 'digest',true);
    raise exception 'A preview digest could be reused with a new workspace version';
  exception when sqlstate 'PT409' then null; end;

  for invalid in select value from jsonb_array_elements(jsonb_build_array(
    backup - 'transaction_revisions', backup || '{"format_version":2}', backup || '{"opening_date":"2026-02-30"}',
    backup || '{"user_id":"forbidden"}', jsonb_set(backup,'{financial_accounts,0,opening_amount_baisa}','1'),
    jsonb_set(backup,'{financial_accounts,0,opening_amount_baisa}','"9223372036854775808"'),
    jsonb_set(backup,'{financial_accounts}',(backup -> 'financial_accounts') || jsonb_build_array(backup #> '{financial_accounts,0}')),
    jsonb_set(backup,'{financial_transactions,0,effective_on}',to_jsonb(opening - 1)),
    jsonb_set(backup,'{transaction_revisions,0,previous_values,id}',to_jsonb(gen_random_uuid()))
  )) loop
    begin
      perform public.preview_workspace_backup(invalid);
      raise exception 'Invalid file passed preview';
    exception when sqlstate 'PT422' then null; end;
    begin
      perform public.restore_workspace_backup(invalid,current_version,repeat('0',64),true);
      raise exception 'Invalid direct RPC payload was accepted';
    exception when sqlstate 'PT422' or sqlstate 'PT409' then null; end;
  end loop;

  incoming := jsonb_set(backup,'{financial_transactions,0,description}','"injected restore write failure"');
  preview := public.preview_workspace_backup(incoming);
  begin
    perform public.restore_workspace_backup(incoming,current_version,preview ->> 'digest',true);
    raise exception 'Expected mid-restore trigger failure';
  exception when sqlstate 'P1101' then null; end;
  perform pg_temp.assert_backup(public.export_workspace_backup() = changed and pg_temp.backup_version() = current_version,
    'Failed restore changed live records or version');

  preview := public.preview_workspace_backup(backup);
  result := public.restore_workspace_backup(backup,current_version,preview ->> 'digest',true);
  perform pg_temp.assert_backup(result ->> 'already_restored' = 'false' and
    pg_temp.backup_version() = (current_version::bigint + 1)::text and public.export_workspace_backup() = backup,
    'Round trip did not restore exact records or did not advance version once');
  perform pg_temp.assert_backup(public.get_transaction_history(corrected) -> 'revisions' = history and
    public.get_financial_report('position',through_on => today - 2) -> 'position' = report and
    public.get_dashboard() - 'data_version' = dashboard, 'Historical report, dashboard or revisions changed after restore');
  result := public.restore_workspace_backup(backup,current_version,preview ->> 'digest',true);
  perform pg_temp.assert_backup(result ->> 'already_restored' = 'true'
    and pg_temp.backup_version() = (current_version::bigint + 1)::text, 'Lost-response retry rewrote the backup');

  perform set_config('request.jwt.claims',(claims || jsonb_build_object('sub',b))::text,true);
  changed := public.export_workspace_backup();
  current_version := pg_temp.backup_version();
  begin
    perform public.restore_workspace_backup(backup,current_version,preview ->> 'digest',true);
    raise exception 'Another user replayed user A preview digest';
  exception when sqlstate 'PT409' then null; end;
  preview := public.preview_workspace_backup(backup);
  begin
    perform public.restore_workspace_backup(backup,current_version,preview ->> 'digest',true);
    raise exception 'Another user claimed stable IDs already owned by A';
  exception when sqlstate 'PT409' then null; end;
  perform pg_temp.assert_backup(public.export_workspace_backup() = changed and pg_temp.backup_version() = current_version,
    'Foreign ID collision changed user B');
  begin
    perform public.preview_workspace_backup(jsonb_set(backup,'{financial_transactions,0,source_account_id}',to_jsonb(b_account)));
    raise exception 'Reference outside the backup accepted';
  exception when sqlstate 'PT422' then null; end;

  perform set_config('request.jwt.claims',(claims || jsonb_build_object('sub',fresh))::text,true);
  perform public.ensure_profile();
  incoming := jsonb_build_object('format_version',1,'opening_date',opening,'financial_accounts',
    jsonb_build_array(
      jsonb_build_object('id',gen_random_uuid(),'name','البنك الأول','account_type','bank','opening_date',opening,
        'opening_amount_baisa','0','created_at',now(),'deactivated_on',null),
      jsonb_build_object('id',gen_random_uuid(),'name','البنك الثاني','account_type','bank','opening_date',opening,
        'opening_amount_baisa','0','created_at',now(),'deactivated_on',null)),
    'categories','[]'::jsonb,'obligations','[]'::jsonb,'savings_goals','[]'::jsonb,
    'budgets','[]'::jsonb,'budget_category_limits','[]'::jsonb,'financial_transactions','[]'::jsonb,'transaction_revisions','[]'::jsonb);
  preview := public.preview_workspace_backup(incoming);
  perform pg_temp.assert_backup(preview #> '{current,opening_date}' = 'null'::jsonb and preview ->> 'workspace_version' = '0',
    'Initial setup preview touched an uninitialized workspace');
  result := public.restore_workspace_backup(incoming,'0',preview ->> 'digest',true);
  perform pg_temp.assert_backup(result ->> 'workspace_version' = '1' and public.get_workspace_setup() ->> 'opening_date' = opening::text,
    'Restore from setup did not preserve the authenticated profile');

  perform set_config('request.jwt.claims',(claims || jsonb_build_object('sub',a,'is_anonymous',true))::text,true);
  begin
    perform public.export_workspace_backup();
    raise exception 'A non-Google or anonymous session exported data';
  exception when insufficient_privilege then null; end;
end;
$$;

set local role anon;
do $$
begin
  begin
    perform public.export_workspace_backup();
    raise exception 'Anonymous export succeeded';
  exception when insufficient_privilege then null; end;
  begin
    perform public.preview_workspace_backup('{}');
    raise exception 'Anonymous preview succeeded';
  exception when insufficient_privilege then null; end;
  begin
    perform public.restore_workspace_backup('{}','0',repeat('0',64),true);
    raise exception 'Anonymous restore succeeded';
  exception when insufficient_privilege then null; end;
end;
$$;

rollback;
