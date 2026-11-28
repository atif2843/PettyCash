alter table public.cash_allocations add column released_amount_minor bigint not null default 0, add column release_reason text;
alter table public.cash_allocations add constraint cash_allocations_released_amount_check check (released_amount_minor>=0 and released_amount_minor<=approved_amount_minor), add constraint cash_allocations_release_reason_check check ((released_amount_minor=0 and release_reason is null) or (released_amount_minor>0 and release_reason is not null and length(btrim(release_reason)) between 1 and 500));
create table public.cash_returns (
 id uuid primary key default gen_random_uuid(),
 organization_id uuid not null,
 allocation_id uuid not null,
 expense_report_id uuid not null,
 cash_account_id uuid not null,
 received_from uuid not null,
 recorded_by uuid not null,
 amount_minor bigint not null check(amount_minor>0),
 currency_code text not null,
 reference text not null check(length(btrim(reference)) between 1 and 200),
 idempotency_key uuid not null,
 received_at timestamptz not null default now(),
 created_at timestamptz not null default now(),
 constraint cash_returns_org_id_unique unique(organization_id,id),
 constraint cash_returns_org_allocation_fk foreign key(organization_id,allocation_id) references public.cash_allocations(organization_id,id) on delete restrict,
 constraint cash_returns_org_report_fk foreign key(organization_id,expense_report_id) references public.expense_reports(organization_id,id) on delete restrict,
 constraint cash_returns_org_account_fk foreign key(organization_id,cash_account_id) references public.cash_accounts(organization_id,id) on delete restrict,
 constraint cash_returns_received_from_fk foreign key(organization_id,received_from) references public.organization_members(organization_id,user_id) on delete restrict,
 constraint cash_returns_recorded_by_fk foreign key(organization_id,recorded_by) references public.organization_members(organization_id,user_id) on delete restrict,
 constraint cash_returns_idempotency_unique unique(organization_id,idempotency_key)
);
create index cash_returns_allocation_received_idx on public.cash_returns(allocation_id,received_at desc);
alter table public.cash_returns enable row level security;
create policy cash_returns_read_participants on public.cash_returns for select to authenticated using (private.is_active_organization_member(organization_id) and (received_from=(select auth.uid()) or recorded_by=(select auth.uid()) or private.has_organization_role(organization_id,'admin'::public.organization_member_role) or private.has_organization_role(organization_id,'approver'::public.organization_member_role)));
revoke insert,update,delete on public.cash_returns from anon,authenticated;
grant select on public.cash_returns to authenticated;;
