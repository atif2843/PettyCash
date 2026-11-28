create or replace function public.get_cash_request_reconciliation(p_request_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid(); r public.petty_cash_requests%rowtype; a public.cash_allocations%rowtype; e public.expense_reports%rowtype; cur text; d bigint; c bigint; reported bigint; approved_expenses bigint; pending_expenses bigint; held bigint; unaccounted bigint;
begin
 if u is null then raise exception 'Authentication required'; end if;
 select * into r from public.petty_cash_requests where id=p_request_id;
 if not found or not private.is_active_organization_member(r.organization_id) or not (r.requester_id=u or private.has_organization_role(r.organization_id,'admin'::public.organization_member_role) or private.has_organization_role(r.organization_id,'approver'::public.organization_member_role)) then raise exception 'Request does not exist or is not accessible'; end if;
 select currency_code into cur from public.organizations where id=r.organization_id;
 select * into a from public.cash_allocations where request_id=r.id;
 if a.id is null then return jsonb_build_object('request_id',r.id,'currency_code',cur,'approved_minor',r.amount_minor,'disbursed_minor',0,'not_yet_issued_minor',r.amount_minor,'reported_expenses_minor',0,'approved_expenses_minor',0,'pending_expenses_minor',0,'returned_minor',0,'currently_held_minor',0,'unaccounted_minor',0,'balanced',false,'expense_report_status',null); end if;
 select coalesce(sum(amount_minor),0) into d from public.cash_disbursements where allocation_id=a.id;
 select coalesce(sum(amount_minor),0) into c from public.cash_returns where allocation_id=a.id;
 select * into e from public.expense_reports where allocation_id=a.id;
 reported:=coalesce(e.total_minor,0);
 approved_expenses:=case when e.status='approved' then reported else 0 end;
 pending_expenses:=case when e.status in ('submitted','returned_for_correction') then reported else 0 end;
 held:=d-reported-c;
 unaccounted:=d-approved_expenses-c;
 return jsonb_build_object(
  'request_id',r.id,'request_number',r.request_number,'allocation_id',a.id,'allocation_status',a.status,'currency_code',cur,
  'approved_minor',a.approved_amount_minor,'disbursed_minor',d,'released_minor',a.released_amount_minor,
  'not_yet_issued_minor',greatest(a.approved_amount_minor-d-a.released_amount_minor,0),
  'reported_expenses_minor',reported,'approved_expenses_minor',approved_expenses,'pending_expenses_minor',pending_expenses,
  'returned_minor',c,'currently_held_minor',held,'unaccounted_minor',unaccounted,
  'expense_report_status',e.status,
  'balanced',(e.status='approved' and held=0 and unaccounted=0 and d+a.released_amount_minor=a.approved_amount_minor)
 );
end $$;
revoke all on function public.get_cash_request_reconciliation(uuid) from public,anon;
grant execute on function public.get_cash_request_reconciliation(uuid) to authenticated;;
