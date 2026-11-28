do $$
declare
  v_table text;
  v_tables text[] := array[
    'petty_cash_requests',
    'request_approvals',
    'cash_accounts',
    'cash_allocations',
    'cash_disbursements',
    'cash_returns',
    'cash_transactions',
    'expense_reports',
    'expense_lines',
    'expense_report_reviews',
    'attachments'
  ];
begin
  if not exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    raise exception 'supabase_realtime publication does not exist.';
  end if;

  foreach v_table in array v_tables loop
    if to_regclass(format('public.%I', v_table)) is not null
       and not exists (
         select 1 from pg_publication_tables
         where pubname = 'supabase_realtime'
           and schemaname = 'public'
           and tablename = v_table
       ) then
      execute format('alter publication supabase_realtime add table public.%I', v_table);
    end if;
  end loop;
end $$;;
