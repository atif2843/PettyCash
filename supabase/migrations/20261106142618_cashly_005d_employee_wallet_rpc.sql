create function public.get_employee_cash_wallet(p_organization_id uuid,p_employee_id uuid default null) returns jsonb language plpgsql stable security definer set search_path='' as $$
declare u uuid:=auth.uid(); emp uuid:=coalesce(p_employee_id,auth.uid()); cur text; allocations jsonb; totals jsonb;
begin
 if u is null then raise exception 'Authentication required'; end if;
 if not private.is_active_organization_member(p_organization_id) then raise exception 'Active organization membership required'; end if;
 if emp<>u and not (private.has_organization_role(p_organization_id,'admin'::public.organization_member_role) or private.has_organization_role(p_organization_id,'approver'::public.organization_member_role)) then raise exception 'You can only view your own wallet'; end if;
 select currency_code into cur from public.organizations where id=p_organization_id;
 select coalesce(jsonb_agg(jsonb_build_object(
  'allocation_id',a.id,'request_id',r.id,'request_number',r.request_number,'purpose',r.purpose,'category',r.category,
  'request_status',r.status,'allocation_status',a.status,'approved_minor',a.approved_amount_minor,
  'disbursed_minor',coalesce(d.amount,0),'released_minor',a.released_amount_minor,
  'not_yet_issued_minor',greatest(a.approved_amount_minor-coalesce(d.amount,0)-a.released_amount_minor,0),
  'expenses_minor',coalesce(er.total_minor,0),'expense_report_status',er.status,
  'returned_minor',coalesce(cr.amount,0),'currently_held_minor',coalesce(d.amount,0)-coalesce(er.total_minor,0)-coalesce(cr.amount,0),
  'currency_code',cur
 ) order by a.created_at desc),'[]'::jsonb) into allocations
 from public.cash_allocations a
 join public.petty_cash_requests r on r.id=a.request_id and r.organization_id=a.organization_id
 left join lateral(select sum(amount_minor) amount from public.cash_disbursements where allocation_id=a.id)d on true
 left join public.expense_reports er on er.allocation_id=a.id
 left join lateral(select sum(amount_minor) amount from public.cash_returns where allocation_id=a.id)cr on true
 where a.organization_id=p_organization_id and a.employee_id=emp;
 select jsonb_build_object(
  'approved_minor',coalesce(sum(a.approved_amount_minor),0),
  'disbursed_minor',coalesce(sum(d.amount),0),
  'released_minor',coalesce(sum(a.released_amount_minor),0),
  'not_yet_issued_minor',coalesce(sum(greatest(a.approved_amount_minor-coalesce(d.amount,0)-a.released_amount_minor,0)),0),
  'reported_expenses_minor',coalesce(sum(er.total_minor),0),
  'returned_minor',coalesce(sum(cr.amount),0),
  'currently_held_minor',coalesce(sum(coalesce(d.amount,0)-coalesce(er.total_minor,0)-coalesce(cr.amount,0)),0)
 ) into totals
 from public.cash_allocations a
 left join lateral(select sum(amount_minor) amount from public.cash_disbursements where allocation_id=a.id)d on true
 left join public.expense_reports er on er.allocation_id=a.id
 left join lateral(select sum(amount_minor) amount from public.cash_returns where allocation_id=a.id)cr on true
 where a.organization_id=p_organization_id and a.employee_id=emp;
 return jsonb_build_object('organization_id',p_organization_id,'employee_id',emp,'currency_code',cur,'totals',totals,'allocations',allocations);
end $$;
revoke all on function public.get_employee_cash_wallet(uuid,uuid) from public,anon;
grant execute on function public.get_employee_cash_wallet(uuid,uuid) to authenticated;;
