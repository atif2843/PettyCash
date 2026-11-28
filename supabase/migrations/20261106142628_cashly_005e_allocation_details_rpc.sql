create function public.get_cash_allocation_details(p_allocation_id uuid) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid(); a public.cash_allocations%rowtype; r public.petty_cash_requests%rowtype; e public.expense_reports%rowtype; cur text; d bigint; c bigint; ds jsonb; cs jsonb; ls jsonb;
begin
 if u is null then raise exception 'Authentication required'; end if;
 select * into a from public.cash_allocations where id=p_allocation_id;
 if not found or not private.is_active_organization_member(a.organization_id) or not (a.employee_id=u or private.has_organization_role(a.organization_id,'admin'::public.organization_member_role) or private.has_organization_role(a.organization_id,'approver'::public.organization_member_role)) then raise exception 'Allocation does not exist or is not accessible'; end if;
 select * into r from public.petty_cash_requests where id=a.request_id;
 select currency_code into cur from public.organizations where id=a.organization_id;
 select * into e from public.expense_reports where allocation_id=a.id;
 select coalesce(sum(amount_minor),0) into d from public.cash_disbursements where allocation_id=a.id;
 select coalesce(sum(amount_minor),0) into c from public.cash_returns where allocation_id=a.id;
 select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'amount_minor',x.amount_minor,'currency_code',x.currency_code,'paid_at',x.paid_at,'paid_by',x.paid_by,'received_by',x.received_by,'cash_account_id',x.cash_account_id,'reference',x.reference,'acknowledged_at',x.acknowledged_at,'acknowledgement_method',x.acknowledgement_method) order by x.paid_at),'[]'::jsonb) into ds from public.cash_disbursements x where x.allocation_id=a.id;
 select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'amount_minor',x.amount_minor,'reference',x.reference,'received_at',x.received_at,'cash_account_id',x.cash_account_id,'received_from',x.received_from,'recorded_by',x.recorded_by) order by x.received_at),'[]'::jsonb) into cs from public.cash_returns x where x.allocation_id=a.id;
 if e.id is null then ls:='[]'::jsonb; else
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'category',x.category,'description',x.description,'amount_minor',x.amount_minor,'expense_date',x.expense_date,'merchant',x.merchant) order by x.expense_date,x.created_at),'[]'::jsonb) into ls from public.expense_lines x where x.expense_report_id=e.id;
 end if;
 return jsonb_build_object(
  'allocation',jsonb_build_object('id',a.id,'status',a.status,'approved_minor',a.approved_amount_minor,'released_minor',a.released_amount_minor,'release_reason',a.release_reason,'created_at',a.created_at,'closed_at',a.closed_at),
  'request',jsonb_build_object('id',r.id,'request_number',r.request_number,'purpose',r.purpose,'category',r.category,'status',r.status,'needed_by',r.needed_by),
  'currency_code',cur,
  'totals',jsonb_build_object('disbursed_minor',d,'not_yet_issued_minor',greatest(a.approved_amount_minor-d-a.released_amount_minor,0),'expenses_minor',coalesce(e.total_minor,0),'returned_minor',c,'currently_held_minor',d-coalesce(e.total_minor,0)-c),
  'disbursements',ds,
  'expense_report',case when e.id is null then null else jsonb_build_object('id',e.id,'status',e.status,'total_minor',e.total_minor,'returned_cash_minor',e.returned_cash_minor,'submitted_at',e.submitted_at,'reviewed_at',e.reviewed_at,'reviewed_by',e.reviewed_by,'review_comments',e.review_comments,'lines',ls) end,
  'cash_returns',cs
 );
end $$;
revoke all on function public.get_cash_allocation_details(uuid) from public,anon;
grant execute on function public.get_cash_allocation_details(uuid) to authenticated;;
