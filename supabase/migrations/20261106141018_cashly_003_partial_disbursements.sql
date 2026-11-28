alter table public.cash_disbursements drop constraint cash_disbursements_one_per_request_unique;
alter table public.cash_disbursements add column allocation_id uuid;
update public.cash_disbursements d
set allocation_id=a.id
from public.cash_allocations a
where a.organization_id=d.organization_id and a.request_id=d.request_id and d.allocation_id is null;
do $check$
begin
 if exists (select 1 from public.cash_disbursements where allocation_id is null) then
   raise exception 'Cannot enforce allocation_id: one or more existing disbursements have no matching allocation.';
 end if;
end
$check$;
alter table public.cash_disbursements alter column allocation_id set not null;
alter table public.cash_disbursements add constraint cash_disbursements_org_allocation_fk
 foreign key (organization_id,allocation_id) references public.cash_allocations(organization_id,id) on delete restrict;
create index cash_disbursements_allocation_paid_idx on public.cash_disbursements(allocation_id,paid_at desc);

drop function public.record_cash_disbursement(uuid,uuid,uuid,uuid,text);

create function public.record_cash_disbursement(
 p_request_id uuid,
 p_cash_account_id uuid,
 p_received_by uuid,
 p_amount_minor bigint,
 p_idempotency_key uuid,
 p_reference text default null
) returns uuid
language plpgsql
security definer
set search_path=''
as $function$
declare
 v_user_id uuid := (select auth.uid());
 v_account public.cash_accounts%rowtype;
 v_request public.petty_cash_requests%rowtype;
 v_allocation public.cash_allocations%rowtype;
 v_existing public.cash_disbursements%rowtype;
 v_balance bigint;
 v_already_disbursed bigint;
 v_new_total bigint;
 v_disbursement_id uuid;
begin
 if v_user_id is null then
   raise exception 'Authentication is required.';
 end if;
 if p_idempotency_key is null then
   raise exception 'An idempotency key is required.';
 end if;
 if p_amount_minor is null or p_amount_minor <= 0 then
   raise exception 'Disbursement amount must be greater than zero.';
 end if;
 if p_reference is not null and (length(btrim(p_reference))=0 or length(btrim(p_reference))>500) then
   raise exception 'Reference must contain between 1 and 500 characters.';
 end if;

 select a.* into v_account
 from public.cash_accounts a
 where a.id=p_cash_account_id
 for update;
 if not found then raise exception 'Cash account does not exist.'; end if;
 if not private.is_active_organization_member(v_account.organization_id)
    or not private.has_organization_role(v_account.organization_id,'admin') then
   raise exception 'Only active organization administrators can disburse cash.';
 end if;
 if not v_account.is_active then raise exception 'The cash account is inactive.'; end if;

 select d.* into v_existing
 from public.cash_disbursements d
 where d.organization_id=v_account.organization_id
   and d.idempotency_key=p_idempotency_key;
 if found then
   if v_existing.request_id<>p_request_id
      or v_existing.cash_account_id<>p_cash_account_id
      or v_existing.received_by<>p_received_by
      or v_existing.amount_minor<>p_amount_minor then
     raise exception 'The idempotency key is already associated with a different disbursement.';
   end if;
   return v_existing.id;
 end if;

 select r.* into v_request
 from public.petty_cash_requests r
 where r.id=p_request_id and r.organization_id=v_account.organization_id
 for update;
 if not found then raise exception 'Request does not exist in this organization.'; end if;
 if v_request.status not in ('approved','partially_disbursed') then
   raise exception 'Only approved or partially disbursed requests can receive cash.';
 end if;

 select a.* into v_allocation
 from public.cash_allocations a
 where a.organization_id=v_request.organization_id and a.request_id=v_request.id
 for update;
 if not found then raise exception 'Approved request has no cash allocation.'; end if;
 if v_allocation.status<>'active' then raise exception 'The cash allocation is not active.'; end if;
 if v_allocation.employee_id<>p_received_by or p_received_by<>v_request.requester_id then
   raise exception 'The recipient must be the employee who owns this allocation.';
 end if;
 if v_allocation.approved_amount_minor<>v_request.amount_minor then
   raise exception 'Allocation amount does not match the approved request. Contact an administrator.';
 end if;

 select coalesce(sum(d.amount_minor),0) into v_already_disbursed
 from public.cash_disbursements d
 where d.allocation_id=v_allocation.id;
 v_new_total:=v_already_disbursed+p_amount_minor;
 if v_new_total>v_allocation.approved_amount_minor then
   raise exception 'Disbursement exceeds the remaining approved amount.';
 end if;

 select coalesce(sum(case when t.direction='in' then t.amount_minor else -t.amount_minor end),0)
 into v_balance
 from public.cash_transactions t
 where t.cash_account_id=v_account.id;
 if v_balance<p_amount_minor then
   raise exception 'The cash account does not have sufficient funds for this disbursement.';
 end if;

 insert into public.cash_disbursements (
   organization_id,request_id,allocation_id,cash_account_id,paid_by,received_by,
   amount_minor,currency_code,idempotency_key,reference
 ) values (
   v_account.organization_id,v_request.id,v_allocation.id,v_account.id,v_user_id,p_received_by,
   p_amount_minor,v_account.currency_code,p_idempotency_key,nullif(btrim(p_reference),'')
 ) returning id into v_disbursement_id;

 insert into public.cash_transactions (
   organization_id,cash_account_id,transaction_type,amount_minor,direction,
   request_id,disbursement_id,created_by,reference
 ) values (
   v_account.organization_id,v_account.id,'disbursement',p_amount_minor,'out',
   v_request.id,v_disbursement_id,v_user_id,v_request.request_number
 );

 update public.petty_cash_requests
 set status=case when v_new_total=v_allocation.approved_amount_minor
                 then 'disbursed'::public.cash_request_status
                 else 'partially_disbursed'::public.cash_request_status end
 where id=v_request.id;

 insert into public.audit_logs (
   organization_id,actor_id,action,entity_type,entity_id,metadata
 ) values (
   v_account.organization_id,v_user_id,'cash_disbursement_recorded','cash_disbursement',
   v_disbursement_id,
   jsonb_build_object('request_id',v_request.id,'allocation_id',v_allocation.id,
     'amount_minor',p_amount_minor,'total_disbursed_minor',v_new_total,
     'approved_amount_minor',v_allocation.approved_amount_minor,
     'remaining_minor',v_allocation.approved_amount_minor-v_new_total)
 );
 return v_disbursement_id;
end;
$function$;

revoke all on function public.record_cash_disbursement(uuid,uuid,uuid,bigint,uuid,text) from public,anon;
grant execute on function public.record_cash_disbursement(uuid,uuid,uuid,bigint,uuid,text) to authenticated;;
