alter table public.organizations enable row level security;
alter table public.profiles enable row level security;
alter table public.departments enable row level security;
alter table public.organization_members enable row level security;
alter table public.organization_member_roles enable row level security;
alter table public.approval_policies enable row level security;
alter table public.petty_cash_requests enable row level security;
alter table public.request_approvals enable row level security;
alter table public.cash_accounts enable row level security;
alter table public.cash_disbursements enable row level security;
alter table public.cash_transactions enable row level security;
alter table public.expense_reports enable row level security;
alter table public.expense_lines enable row level security;
alter table public.attachments enable row level security;
alter table public.audit_logs enable row level security;
alter table public.notification_outbox enable row level security;
revoke all on table
  public.organizations,
  public.profiles,
  public.departments,
  public.organization_members,
  public.organization_member_roles,
  public.approval_policies,
  public.petty_cash_requests,
  public.request_approvals,
  public.cash_accounts,
  public.cash_disbursements,
  public.cash_transactions,
  public.expense_reports,
  public.expense_lines,
  public.attachments,
  public.audit_logs,
  public.notification_outbox
from anon, authenticated;
grant all on table
  public.organizations,
  public.profiles,
  public.departments,
  public.organization_members,
  public.organization_member_roles,
  public.approval_policies,
  public.petty_cash_requests,
  public.request_approvals,
  public.cash_accounts,
  public.cash_disbursements,
  public.cash_transactions,
  public.expense_reports,
  public.expense_lines,
  public.attachments,
  public.audit_logs,
  public.notification_outbox
to service_role;
revoke all on sequence public.cash_request_number_seq from anon, authenticated;
grant usage, select on sequence public.cash_request_number_seq to service_role;
comment on schema private is
  'Internal functions not exposed through the Supabase Data API.';
comment on table public.cash_transactions is
  'Authoritative append-only cash ledger. Financial writes are reserved for trusted database operations.';
comment on table public.audit_logs is
  'Organization audit history. Financial and authorization events are written by trusted database operations.';
