alter table public.organization_member_roles drop constraint organization_member_roles_supported_role_check;
alter table public.organization_member_roles add constraint organization_member_roles_supported_role_check check (role in ('employee'::public.organization_member_role,'approver'::public.organization_member_role,'cashier'::public.organization_member_role,'admin'::public.organization_member_role));
create policy cash_requests_approver_read on public.petty_cash_requests for select to authenticated using (private.is_active_organization_member(organization_id) and private.has_organization_role(organization_id,'approver'::public.organization_member_role) and status in ('submitted','pending_approval','approved','rejected','returned_for_correction','partially_disbursed','disbursed','reconciliation_pending','closed','disputed'));
create policy request_approvals_approver_read on public.request_approvals for select to authenticated using (private.is_active_organization_member(organization_id) and private.has_organization_role(organization_id,'approver'::public.organization_member_role));
create policy expense_reports_approver_read on public.expense_reports for select to authenticated using (private.is_active_organization_member(organization_id) and private.has_organization_role(organization_id,'approver'::public.organization_member_role));
create policy expense_lines_approver_read on public.expense_lines for select to authenticated using (private.is_active_organization_member(organization_id) and private.has_organization_role(organization_id,'approver'::public.organization_member_role));
create policy attachments_approver_read on public.attachments for select to authenticated using (private.is_active_organization_member(organization_id) and private.has_organization_role(organization_id,'approver'::public.organization_member_role) and expense_line_id is not null);
do $migration$ declare v_def text; begin
 select pg_get_functiondef(p.oid) into v_def from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname='decide_cash_request' and pg_get_function_identity_arguments(p.oid)='p_request_id uuid, p_decision approval_decision, p_comments text';
 if v_def is null then raise exception 'Approval function signature mismatch'; end if;
 if position('or not private.has_organization_role(v_request.organization_id, ''admin'')' in v_def)=0 then raise exception 'Approval function authorization block changed; refusing unsafe edit'; end if;
 v_def:=replace(v_def,'or not private.has_organization_role(v_request.organization_id, ''admin'')','or not (private.has_organization_role(v_request.organization_id, ''admin'') or private.has_organization_role(v_request.organization_id, ''approver''))');
 v_def:=replace(v_def,'Only organization administrators can decide requests.','Only organization administrators or approvers can decide requests.');
 execute v_def;
end $migration$;;
