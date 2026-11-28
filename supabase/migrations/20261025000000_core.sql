create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
create type public.organization_member_role as enum (
  'employee',
  'approver',
  'cashier',
  'admin'
);
create type public.cash_request_status as enum (
  'draft',
  'submitted',
  'pending_approval',
  'approved',
  'rejected',
  'returned_for_correction',
  'cancelled',
  'partially_disbursed',
  'disbursed',
  'reconciliation_pending',
  'closed',
  'disputed'
);
create type public.approval_decision as enum (
  'approved',
  'rejected',
  'returned_for_correction'
);
create type public.expense_report_status as enum (
  'draft',
  'submitted',
  'approved',
  'returned_for_correction',
  'rejected'
);
create type public.cash_transaction_type as enum (
  'opening_balance',
  'replenishment',
  'disbursement',
  'cash_return',
  'adjustment',
  'reversal'
);
create type public.cash_direction as enum ('in', 'out');
create type public.notification_status as enum (
  'pending',
  'processing',
  'sent',
  'failed'
);
create table public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) > 0),
  currency_code text not null default 'INR'
    check (currency_code ~ '^[A-Z]{3}$'),
  timezone text not null default 'Asia/Kolkata'
    check (length(btrim(timezone)) > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint organizations_id_currency_unique unique (id, currency_code)
);
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null check (length(btrim(full_name)) > 0),
  email text,
  phone text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.departments (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id)
    on delete restrict,
  name text not null check (length(btrim(name)) > 0),
  manager_id uuid,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint departments_organization_id_id_unique
    unique (organization_id, id),
  constraint departments_organization_name_unique
    unique (organization_id, name)
);
create table public.organization_members (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id)
    on delete restrict,
  user_id uuid not null references public.profiles(id) on delete restrict,
  department_id uuid,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint organization_members_org_user_unique
    unique (organization_id, user_id),
  constraint organization_members_department_same_org_fk
    foreign key (organization_id, department_id)
    references public.departments (organization_id, id)
    on delete restrict
);
alter table public.departments
  add constraint departments_manager_membership_same_org_fk
  foreign key (organization_id, manager_id)
  references public.organization_members (organization_id, user_id)
  on delete set null (manager_id);
create table public.organization_member_roles (
  organization_id uuid not null,
  user_id uuid not null,
  role public.organization_member_role not null,
  created_at timestamptz not null default now(),
  primary key (organization_id, user_id, role),
  constraint organization_member_roles_membership_fk
    foreign key (organization_id, user_id)
    references public.organization_members (organization_id, user_id)
    on delete cascade
);
create table public.approval_policies (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references public.organizations(id)
    on delete restrict,
  department_id uuid,
  approval_level integer not null check (approval_level > 0),
  approver_id uuid not null,
  minimum_amount_minor bigint not null default 0
    check (minimum_amount_minor >= 0),
  maximum_amount_minor bigint,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint approval_policies_amount_range_check
    check (
      maximum_amount_minor is null
      or maximum_amount_minor >= minimum_amount_minor
    ),
  constraint approval_policies_org_id_unique
    unique (organization_id, id),
  constraint approval_policies_department_same_org_fk
    foreign key (organization_id, department_id)
    references public.departments (organization_id, id)
    on delete restrict,
  constraint approval_policies_approver_membership_fk
    foreign key (organization_id, approver_id)
    references public.organization_members (organization_id, user_id)
    on delete restrict
);
create index departments_manager_id_idx
  on public.departments (manager_id)
  where manager_id is not null;
create index organization_members_user_active_idx
  on public.organization_members (user_id, organization_id)
  where is_active;
create index organization_member_roles_user_role_idx
  on public.organization_member_roles (user_id, role, organization_id);
create index approval_policies_scope_active_idx
  on public.approval_policies (organization_id, department_id, approval_level)
  where is_active;
create or replace function private.set_updated_at()
returns trigger
language plpgsql
set search_path = pg_catalog
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;
create trigger organizations_set_updated_at
  before update on public.organizations
  for each row execute function private.set_updated_at();
create trigger profiles_set_updated_at
  before update on public.profiles
  for each row execute function private.set_updated_at();
create trigger organization_members_set_updated_at
  before update on public.organization_members
  for each row execute function private.set_updated_at();
create trigger approval_policies_set_updated_at
  before update on public.approval_policies
  for each row execute function private.set_updated_at();
