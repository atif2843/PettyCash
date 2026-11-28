do $migration$
declare
 v_org_id uuid := 'cc0dc346-8aa2-4760-9cee-cb9fb96f7c38';
 v_report_id uuid := '8e28741e-342d-4d84-90e3-3fa2dac869fc';
 v_admin_id uuid := 'f5182741-db0d-493d-898a-38f3528aa9f3';
 v_total bigint;
 v_disbursed bigint;
 v_comment text := 'Returned for correction: the submitted expense total exceeds the cash disbursed for this allocation. Submitted expenses: 11,000 halalas (SAR 110.00); cash disbursed: 1,000 halalas (SAR 10.00). Please verify the receipt and correct the amount or request the additional approved disbursement before resubmitting.';
begin
 if not exists (
   select 1 from public.organizations
   where id=v_org_id and currency_code='SAR'
 ) then
   raise exception 'Expected Saudi organization with SAR currency was not found; no changes applied.';
 end if;
 if not exists (
   select 1 from public.organization_members
   where organization_id=v_org_id and user_id=v_admin_id and is_active
 ) or not exists (
   select 1 from public.organization_member_roles
   where organization_id=v_org_id and user_id=v_admin_id and role='admin'
 ) then
   raise exception 'Expected active organization admin was not found; no changes applied.';
 end if;
 select total_minor into v_total from public.expense_reports
 where id=v_report_id and organization_id=v_org_id for update;
 if not found then raise exception 'Expected mismatched expense report not found.'; end if;
 select coalesce(sum(amount_minor),0) into v_disbursed
 from public.cash_disbursements
 where allocation_id=(select allocation_id from public.expense_reports where id=v_report_id);
 if v_total<=v_disbursed then
   raise exception 'The expense report no longer exceeds its disbursement; refusing to return it.';
 end if;
 update public.organizations
 set timezone='Asia/Riyadh',updated_at=now()
 where id=v_org_id;

 update public.expense_reports
 set status='returned_for_correction',
     reviewed_by=v_admin_id,
     reviewed_at=now(),
     review_comments=v_comment
 where id=v_report_id;

 insert into public.expense_report_reviews(
   organization_id,expense_report_id,reviewer_id,decision,comments
 ) values (
   v_org_id,v_report_id,v_admin_id,'returned_for_correction',v_comment
 );

 insert into public.audit_logs(
   organization_id,actor_id,action,entity_type,entity_id,metadata
 ) values (
   v_org_id,v_admin_id,'expense_report_returned_for_correction',
   'expense_report',v_report_id,
   jsonb_build_object(
     'reason','reported expenses exceed disbursed allocation',
     'reported_expenses_minor',v_total,
     'disbursed_minor',v_disbursed,
     'currency_code','SAR',
     'timezone_updated_to','Asia/Riyadh'
   )
 );
end
$migration$;;
