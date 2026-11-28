create sequence public.cash_request_number_seq;
create table public.petty_cash_requests (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id)
    on delete restrict,
  request_number text not null default (
    'PC-' || lpad(nextval('public.cash_request_number_seq')::text, 8, '0')
  ),
  requester_id uuid not null,
  department_id uuid,
  purpose text not null check (length(btrim(purpose)) > 0),
  category text check (category is null or length(btrim(category)) > 0),
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null default 'INR'
    check (currency_code ~ '^[A-Z]{3}$'),
  needed_by date,
  status public.cash_request_status not null default 'draft',
  current_approval_level integer not null default 1
    check (current_approval_level > 0),
  submitted_at timestamptz,
  approved_at timestamptz,
  rejected_at timestamptz,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint petty_cash_requests_org_request_number_unique
    unique (organization_id, request_number),
  constraint petty_cash_requests_org_id_unique
    unique (organization_id, id),
  constraint petty_cash_requests_organization_currency_fk
    foreign key (organization_id, currency_code)
    references public.organizations (id, currency_code)
    on delete restrict,
  constraint petty_cash_requests_requester_membership_fk
    foreign key (organization_id, requester_id)
    references public.organization_members (organization_id, user_id)
    on delete restrict,
  constraint petty_cash_requests_department_same_org_fk
    foreign key (organization_id, department_id)
    references public.departments (organization_id, id)
    on delete restrict
);
create table public.request_approvals (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  request_id uuid not null,
  approval_round integer not null default 1 check (approval_round > 0),
  approval_level integer not null check (approval_level > 0),
  approver_id uuid not null,
  decision public.approval_decision not null,
  comments text check (comments is null or length(btrim(comments)) > 0),
  decided_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  constraint request_approvals_org_request_approver_unique
    unique (organization_id, request_id, approval_round, approval_level, approver_id),
  constraint request_approvals_org_id_unique
    unique (organization_id, id),
  constraint request_approvals_request_same_org_fk
    foreign key (organization_id, request_id)
    references public.petty_cash_requests (organization_id, id)
    on delete restrict,
  constraint request_approvals_approver_membership_fk
    foreign key (organization_id, approver_id)
    references public.organization_members (organization_id, user_id)
    on delete restrict
);
create table public.cash_accounts (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id)
    on delete restrict,
  name text not null check (length(btrim(name)) > 0),
  custodian_id uuid,
  currency_code text not null default 'INR'
    check (currency_code ~ '^[A-Z]{3}$'),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint cash_accounts_org_name_unique unique (organization_id, name),
  constraint cash_accounts_org_id_unique unique (organization_id, id),
  constraint cash_accounts_organization_currency_fk
    foreign key (organization_id, currency_code)
    references public.organizations (id, currency_code)
    on delete restrict,
  constraint cash_accounts_custodian_membership_fk
    foreign key (organization_id, custodian_id)
    references public.organization_members (organization_id, user_id)
    on delete restrict
);
create table public.cash_disbursements (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  request_id uuid not null,
  cash_account_id uuid not null,
  paid_by uuid not null,
  received_by uuid not null,
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null default 'INR'
    check (currency_code ~ '^[A-Z]{3}$'),
  paid_at timestamptz not null default now(),
  acknowledged_at timestamptz,
  acknowledgement_method text
    check (
      acknowledgement_method is null
      or acknowledgement_method in ('in_person', 'digital', 'other')
    ),
  reference text check (reference is null or length(btrim(reference)) > 0),
  idempotency_key uuid,
  created_at timestamptz not null default now(),
  constraint cash_disbursements_one_per_request_unique unique (request_id),
  constraint cash_disbursements_org_id_unique unique (organization_id, id),
  constraint cash_disbursements_organization_currency_fk
    foreign key (organization_id, currency_code)
    references public.organizations (id, currency_code)
    on delete restrict,
  constraint cash_disbursements_acknowledgement_check
    check (
      (acknowledged_at is null and acknowledgement_method is null)
      or (acknowledged_at is not null and acknowledgement_method is not null)
    ),
  constraint cash_disbursements_org_request_fk
    foreign key (organization_id, request_id)
    references public.petty_cash_requests (organization_id, id)
    on delete restrict,
  constraint cash_disbursements_org_account_fk
    foreign key (organization_id, cash_account_id)
    references public.cash_accounts (organization_id, id)
    on delete restrict,
  constraint cash_disbursements_payer_membership_fk
    foreign key (organization_id, paid_by)
    references public.organization_members (organization_id, user_id)
    on delete restrict,
  constraint cash_disbursements_recipient_membership_fk
    foreign key (organization_id, received_by)
    references public.organization_members (organization_id, user_id)
    on delete restrict
);
create unique index cash_disbursements_idempotency_key_unique
  on public.cash_disbursements (organization_id, idempotency_key)
  where idempotency_key is not null;
create table public.expense_reports (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  disbursement_id uuid not null,
  submitted_by uuid not null,
  status public.expense_report_status not null default 'draft',
  total_minor bigint not null default 0 check (total_minor >= 0),
  returned_cash_minor bigint not null default 0 check (returned_cash_minor >= 0),
  submitted_at timestamptz,
  reviewed_by uuid,
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint expense_reports_one_per_disbursement_unique
    unique (disbursement_id),
  constraint expense_reports_org_id_unique unique (organization_id, id),
  constraint expense_reports_review_check
    check (
      (reviewed_by is null and reviewed_at is null)
      or (reviewed_by is not null and reviewed_at is not null)
    ),
  constraint expense_reports_disbursement_same_org_fk
    foreign key (organization_id, disbursement_id)
    references public.cash_disbursements (organization_id, id)
    on delete restrict,
  constraint expense_reports_submitter_membership_fk
    foreign key (organization_id, submitted_by)
    references public.organization_members (organization_id, user_id)
    on delete restrict,
  constraint expense_reports_reviewer_membership_fk
    foreign key (organization_id, reviewed_by)
    references public.organization_members (organization_id, user_id)
    on delete restrict
);
create table public.expense_lines (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  expense_report_id uuid not null,
  category text not null check (length(btrim(category)) > 0),
  description text not null check (length(btrim(description)) > 0),
  amount_minor bigint not null check (amount_minor > 0),
  expense_date date not null,
  merchant text check (merchant is null or length(btrim(merchant)) > 0),
  created_at timestamptz not null default now(),
  constraint expense_lines_org_id_unique unique (organization_id, id),
  constraint expense_lines_report_same_org_fk
    foreign key (organization_id, expense_report_id)
    references public.expense_reports (organization_id, id)
    on delete restrict
);
create table public.attachments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id)
    on delete restrict,
  uploaded_by uuid not null,
  request_id uuid,
  expense_line_id uuid,
  storage_path text not null check (length(btrim(storage_path)) > 0),
  original_filename text,
  mime_type text,
  size_bytes bigint check (size_bytes is null or size_bytes > 0),
  created_at timestamptz not null default now(),
  constraint attachments_exactly_one_parent_check
    check ((request_id is null) <> (expense_line_id is null)),
  constraint attachments_org_storage_path_unique
    unique (organization_id, storage_path),
  constraint attachments_uploader_membership_fk
    foreign key (organization_id, uploaded_by)
    references public.organization_members (organization_id, user_id)
    on delete restrict,
  constraint attachments_request_same_org_fk
    foreign key (organization_id, request_id)
    references public.petty_cash_requests (organization_id, id)
    on delete restrict,
  constraint attachments_expense_line_same_org_fk
    foreign key (organization_id, expense_line_id)
    references public.expense_lines (organization_id, id)
    on delete restrict
);
create table public.cash_transactions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  cash_account_id uuid not null,
  transaction_type public.cash_transaction_type not null,
  amount_minor bigint not null check (amount_minor > 0),
  direction public.cash_direction not null,
  request_id uuid,
  disbursement_id uuid,
  expense_report_id uuid,
  reference text check (reference is null or length(btrim(reference)) > 0),
  description text check (description is null or length(btrim(description)) > 0),
  created_by uuid not null,
  created_at timestamptz not null default now(),
  reversal_of uuid,
  constraint cash_transactions_org_id_unique unique (organization_id, id),
  constraint cash_transactions_source_shape_check
    check (
      case transaction_type
        when 'opening_balance' then
          direction = 'in'
          and request_id is null
          and disbursement_id is null
          and expense_report_id is null
          and reference is not null
        when 'replenishment' then
          direction = 'in'
          and request_id is null
          and disbursement_id is null
          and expense_report_id is null
          and reference is not null
        when 'disbursement' then
          direction = 'out'
          and request_id is not null
          and disbursement_id is not null
          and expense_report_id is null
        when 'cash_return' then
          direction = 'in'
          and request_id is not null
          and disbursement_id is null
        when 'adjustment' then
          reference is not null
          and description is not null
          and reversal_of is null
        when 'reversal' then
          reversal_of is not null
          and reference is not null
      end
    ),
  constraint cash_transactions_disbursement_unique unique (disbursement_id),
  constraint cash_transactions_reversal_unique unique (reversal_of),
  constraint cash_transactions_account_same_org_fk
    foreign key (organization_id, cash_account_id)
    references public.cash_accounts (organization_id, id)
    on delete restrict,
  constraint cash_transactions_request_same_org_fk
    foreign key (organization_id, request_id)
    references public.petty_cash_requests (organization_id, id)
    on delete restrict,
  constraint cash_transactions_disbursement_same_org_fk
    foreign key (organization_id, disbursement_id)
    references public.cash_disbursements (organization_id, id)
    on delete restrict,
  constraint cash_transactions_report_same_org_fk
    foreign key (organization_id, expense_report_id)
    references public.expense_reports (organization_id, id)
    on delete restrict,
  constraint cash_transactions_creator_membership_fk
    foreign key (organization_id, created_by)
    references public.organization_members (organization_id, user_id)
    on delete restrict,
  constraint cash_transactions_reversal_same_org_fk
    foreign key (organization_id, reversal_of)
    references public.cash_transactions (organization_id, id)
    on delete restrict
);
create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id)
    on delete restrict,
  actor_id uuid,
  action text not null check (length(btrim(action)) > 0),
  entity_type text not null check (length(btrim(entity_type)) > 0),
  entity_id uuid,
  metadata jsonb not null default '{}'::jsonb
    check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now(),
  constraint audit_logs_actor_membership_fk
    foreign key (organization_id, actor_id)
    references public.organization_members (organization_id, user_id)
    on delete restrict
);
create table public.notification_outbox (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  user_id uuid not null,
  event_type text not null check (length(btrim(event_type)) > 0),
  payload jsonb not null default '{}'::jsonb
    check (jsonb_typeof(payload) = 'object'),
  status public.notification_status not null default 'pending',
  attempts integer not null default 0 check (attempts >= 0),
  last_error text,
  created_at timestamptz not null default now(),
  sent_at timestamptz,
  constraint notification_outbox_sent_at_check
    check ((status = 'sent') = (sent_at is not null)),
  constraint notification_outbox_recipient_membership_fk
    foreign key (organization_id, user_id)
    references public.organization_members (organization_id, user_id)
    on delete restrict
);
create index petty_cash_requests_org_status_created_idx
  on public.petty_cash_requests (organization_id, status, created_at desc);
create index petty_cash_requests_requester_created_idx
  on public.petty_cash_requests (requester_id, created_at desc);
create index request_approvals_approver_decision_created_idx
  on public.request_approvals (approver_id, decision, created_at desc);
create index cash_accounts_active_org_idx
  on public.cash_accounts (organization_id, name)
  where is_active;
create index cash_disbursements_org_paid_at_idx
  on public.cash_disbursements (organization_id, paid_at desc);
create index expense_reports_org_status_created_idx
  on public.expense_reports (organization_id, status, created_at desc);
create index expense_reports_submitter_created_idx
  on public.expense_reports (submitted_by, created_at desc);
create index expense_lines_report_date_idx
  on public.expense_lines (organization_id, expense_report_id, expense_date);
create index attachments_request_idx
  on public.attachments (organization_id, request_id)
  where request_id is not null;
create index attachments_expense_line_idx
  on public.attachments (organization_id, expense_line_id)
  where expense_line_id is not null;
create index cash_transactions_account_created_idx
  on public.cash_transactions (cash_account_id, created_at desc);
create index cash_transactions_org_created_idx
  on public.cash_transactions (organization_id, created_at desc);
create index audit_logs_org_created_idx
  on public.audit_logs (organization_id, created_at desc);
create index notification_outbox_pending_created_idx
  on public.notification_outbox (created_at)
  where status = 'pending';
create trigger petty_cash_requests_set_updated_at
  before update on public.petty_cash_requests
  for each row execute function private.set_updated_at();
create trigger cash_accounts_set_updated_at
  before update on public.cash_accounts
  for each row execute function private.set_updated_at();
create trigger expense_reports_set_updated_at
  before update on public.expense_reports
  for each row execute function private.set_updated_at();
