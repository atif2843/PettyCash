create function public.close_cash_allocation(p_allocation_id uuid) returns boolean language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); a public.cash_allocations%rowtype; r public.petty_cash_requests%rowtype; e public.expense_reports%rowtype; d bigint; c bigint;
begin
 if u is null then raise exception 'Authentication required'; end if;
 select * into a from public.cash_allocations where id=p_allocation_id for update;
 if not found or not private.is_active_organization_member(a.organization_id) or not private.has_organization_role(a.organization_id,'admin'::public.organization_member_role) then raise exception 'Admin access required'; end if;
 if a.status not in ('active','reconciliation_pending') then raise exception 'Open allocation not found'; end if;
 select * into r from public.petty_cash_requests where id=a.request_id for update;
 select coalesce(sum(amount_minor),0) into d from public.cash_disbursements where allocation_id=a.id;
 if d+a.released_amount_minor<>a.approved_amount_minor then raise exception 'Allocation must be fully disbursed or have its remainder explicitly released'; end if;
 select * into e from public.expense_reports where allocation_id=a.id for update;
 if not found or e.status<>'approved' then raise exception 'Approved expense report required'; end if;
 select coalesce(sum(amount_minor),0) into c from public.cash_returns where allocation_id=a.id;
 if d-e.total_minor-c<>0 then raise exception 'Allocation has an unreconciled balance'; end if;
 update public.cash_allocations set status='closed',closed_at=now() where id=a.id;
 update public.petty_cash_requests set status='closed' where id=r.id;
 insert into public.audit_logs(organization_id,actor_id,action,entity_type,entity_id,metadata)
 values(r.organization_id,u,'cash_allocation_closed','cash_allocation',a.id,jsonb_build_object('request_id',r.id,'disbursed_minor',d,'approved_expenses_minor',e.total_minor,'returned_minor',c,'released_minor',a.released_amount_minor,'currency_code',r.currency_code));
 return true;
end $$;
revoke all on function public.close_cash_allocation(uuid) from public,anon;
grant execute on function public.close_cash_allocation(uuid) to authenticated;;
