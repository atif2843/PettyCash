create function public.record_cash_return(p_allocation_id uuid,p_cash_account_id uuid,p_amount_minor bigint,p_reference text,p_idempotency_key uuid)
returns uuid language plpgsql security definer set search_path=''
as $function$
declare
 v_user_id uuid := (select auth.uid());
 v_allocation public.cash_allocations%rowtype;
 v_account public.cash_accounts%rowtype;
 v_report public.expense_reports%rowtype;
 v_existing public.cash_returns%rowtype;
 v_disbursed bigint;
 v_returned bigint;
 v_remaining bigint;
 v_return_id uuid;
 v_transaction_id uuid;
begin
 if v_user_id is null then raise exception 'Authentication is required.'; end if;
 if p_amount_minor is null or p_amount_minor<=0 then raise exception 'Return amount must be positive.'; end if;
 if p_idempotency_key is null then raise exception 'An idempotency key is required.'; end if;
 if p_reference is null or length(btrim(p_reference))=0 or length(btrim(p_reference))>200 then raise exception 'A valid return reference is required.'; end if;
 select a.* into v_allocation from public.cash_allocations a where a.id=p_allocation_id for update;
 if not found then raise exception 'Cash allocation does not exist.'; end if;
 if not private.is_active_organization_member(v_allocation.organization_id) or not private.has_organization_role(v_allocation.organization_id,'admin'::public.organization_member_role) then raise exception 'Only an active organization administrator can record cash returns.'; end if;
 if v_allocation.status<>'active' then raise exception 'Cash allocation is not active.'; end if;
 select ca.* into v_account from public.cash_accounts ca where ca.id=p_cash_account_id and ca.organization_id=v_allocation.organization_id for update;
 if not found or not v_account.is_active then raise exception 'Active cash account does not exist in this organization.'; end if;
 select cr.* into v_existing from public.cash_returns cr where cr.organization_id=v_allocation.organization_id and cr.idempotency_key=p_idempotency_key;
 if found then
  if v_existing.allocation_id<>p_allocation_id or v_existing.cash_account_id<>p_cash_account_id or v_existing.amount_minor<>p_amount_minor or v_existing.reference<>btrim(p_reference) then raise exception 'Idempotency key is already used for a different cash return.'; end if;
  return v_existing.id;
 end if;
 select er.* into v_report from public.expense_reports er where er.allocation_id=v_allocation.id for update;
 if not found or v_report.status<>'approved' then raise exception 'An approved expense report is required before recording a cash return.'; end if;
 select coalesce(sum(d.amount_minor),0) into v_disbursed from public.cash_disbursements d where d.allocation_id=v_allocation.id;
 select coalesce(sum(cr.amount_minor),0) into v_returned from public.cash_returns cr where cr.allocation_id=v_allocation.id;
 v_remaining:=v_disbursed-v_report.total_minor-v_returned;
 if v_remaining<0 or p_amount_minor>v_remaining then raise exception 'Cash return exceeds the remaining unreconciled disbursed amount.'; end if;
 insert into public.cash_returns(organization_id,allocation_id,expense_report_id,cash_account_id,received_from,recorded_by,amount_minor,currency_code,reference,idempotency_key)
 values(v_allocation.organization_id,v_allocation.id,v_report.id,v_account.id,v_allocation.employee_id,v_user_id,p_amount_minor,v_account.currency_code,btrim(p_reference),p_idempotency_key)
 returning id into v_return_id;
 insert into public.cash_transactions(organization_id,cash_account_id,transaction_type,amount_minor,direction,request_id,expense_report_id,created_by,reference,description)
 values(v_allocation.organization_id,v_account.id,'cash_return',p_amount_minor,'in',v_allocation.request_id,v_report.id,v_user_id,btrim(p_reference),'Cash returned against approved allocation expenses.')
 returning id into v_transaction_id;
 update public.expense_reports set returned_cash_minor=v_returned+p_amount_minor where id=v_report.id;
 insert into public.audit_logs(organization_id,actor_id,action,entity_type,entity_id,metadata)
 values(v_allocation.organization_id,v_user_id,'cash_return_recorded','cash_return',v_return_id,jsonb_build_object('allocation_id',v_allocation.id,'expense_report_id',v_report.id,'cash_transaction_id',v_transaction_id,'amount_minor',p_amount_minor,'currency_code',v_account.currency_code,'reference',btrim(p_reference)));
 return v_return_id;
end;
$function$;
revoke all on function public.record_cash_return(uuid,uuid,bigint,text,uuid) from public,anon;
grant execute on function public.record_cash_return(uuid,uuid,bigint,text,uuid) to authenticated;

create function public.release_cash_allocation_remainder(p_allocation_id uuid,p_reason text)
returns bigint language plpgsql security definer set search_path=''
as $function$
declare
 v_user_id uuid := (select auth.uid());
 v_allocation public.cash_allocations%rowtype;
 v_disbursed bigint;
 v_release bigint;
begin
 if v_user_id is null then raise exception 'Authentication is required.'; end if;
 if p_reason is null or length(btrim(p_reason))<5 or length(btrim(p_reason))>500 then raise exception 'A release reason of 5 to 500 characters is required.'; end if;
 select a.* into v_allocation from public.cash_allocations a where a.id=p_allocation_id for update;
 if not found or not private.is_active_organization_member(v_allocation.organization_id) or not private.has_organization_role(v_allocation.organization_id,'admin'::public.organization_member_role) then raise exception 'Only an active organization administrator can release an allocation remainder.'; end if;
 if v_allocation.status<>'active' then raise exception 'Cash allocation is not active.'; end if;
 select coalesce(sum(d.amount_minor),0) into v_disbursed from public.cash_disbursements d where d.allocation_id=v_allocation.id;
 v_release:=v_allocation.approved_amount_minor-v_disbursed-v_allocation.released_amount_minor;
 if v_release<0 then raise exception 'Disbursed amount exceeds the approved allocation.'; end if;
 if v_release=0 then return 0; end if;
 update public.cash_allocations set released_amount_minor=released_amount_minor+v_release,release_reason=btrim(p_reason) where id=v_allocation.id;
 insert into public.audit_logs(organization_id,actor_id,action,entity_type,entity_id,metadata)
 values(v_allocation.organization_id,v_user_id,'cash_allocation_remainder_released','cash_allocation',v_allocation.id,jsonb_build_object('released_amount_minor',v_release,'currency_code',(select currency_code from public.organizations where id=v_allocation.organization_id),'reason',btrim(p_reason)));
 return v_release;
end;
$function$;
revoke all on function public.release_cash_allocation_remainder(uuid,text) from public,anon;
grant execute on function public.release_cash_allocation_remainder(uuid,text) to authenticated;;
