create table public.cash_allocations (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null,
  request_id uuid not null,
  employee_id uuid not null,
  approved_amount_minor bigint not null check (approved_amount_minor > 0),
  status text not null default 'active' check (status in ('active','reconciliation_pending','completed','closed','disputed')),
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  constraint cash_allocations_org_id_unique unique (organization_id,id),
  constraint cash_allocations_one_per_request unique (request_id),
  constraint cash_allocations_org_request_fk foreign key (organization_id,request_id)
    references public.petty_cash_requests(organization_id,id) on delete restrict,
  constraint cash_allocations_employee_membership_fk foreign key (organization_id,employee_id)
    references public.organization_members(organization_id,user_id) on delete restrict,
  constraint cash_allocations_closed_at_check check ((status='closed' and closed_at is not null) or (status<>'closed' and closed_at is null))
);
create index cash_allocations_employee_idx on public.cash_allocations(organization_id,employee_id,created_at desc);
create index cash_allocations_status_idx on public.cash_allocations(organization_id,status);
alter table public.cash_allocations enable row level security;
create policy cash_allocations_read_participants on public.cash_allocations for select to authenticated
using (private.is_active_organization_member(organization_id) and (
  employee_id=(select auth.uid())
  or private.has_organization_role(organization_id,'admin'::public.organization_member_role)
  or private.has_organization_role(organization_id,'approver'::public.organization_member_role)
));
revoke insert,update,delete on public.cash_allocations from anon,authenticated;
grant select on public.cash_allocations to authenticated;
insert into public.cash_allocations (organization_id,request_id,employee_id,approved_amount_minor,status)
select r.organization_id,r.id,r.requester_id,r.amount_minor,'active'
from public.petty_cash_requests r
where r.status in ('approved','partially_disbursed','disbursed','reconciliation_pending','closed','disputed')
on conflict (request_id) do nothing;
do $migration$
declare v_def text;
begin
 select pg_get_functiondef(p.oid) into v_def
 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
 where n.nspname='public' and p.proname='decide_cash_request'
 and pg_get_function_identity_arguments(p.oid)='p_request_id uuid, p_decision approval_decision, p_comments text';
 if v_def is null then raise exception 'Approval function not found'; end if;
 if position('insert into public.cash_allocations' in v_def)>0 then raise exception 'Allocation creation already present; refusing duplicate edit'; end if;
 v_def:=replace(v_def,
 '  insert into public.audit_logs (',
 '  if v_status = ''approved'' then
    insert into public.cash_allocations (organization_id,request_id,employee_id,approved_amount_minor)
    values (v_request.organization_id,v_request.id,v_request.requester_id,v_request.amount_minor)
    on conflict (request_id) do nothing;
  end if;

  insert into public.audit_logs (');
 if position('insert into public.cash_allocations' in v_def)=0 then raise exception 'Could not safely add allocation creation'; end if;
 execute v_def;
end
$migration$;;
