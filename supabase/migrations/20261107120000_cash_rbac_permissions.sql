DROP POLICY IF EXISTS cash_accounts_read_by_admins ON public.cash_accounts;
CREATE POLICY cash_accounts_read_by_admins_and_cashiers
ON public.cash_accounts
FOR SELECT
USING (
  private.is_active_organization_member(organization_id)
  AND (
    private.has_organization_role(organization_id, 'admin'::public.organization_member_role)
    OR private.has_organization_role(organization_id, 'cashier'::public.organization_member_role)
  )
);

DROP POLICY IF EXISTS cash_transactions_read_by_admins ON public.cash_transactions;
CREATE POLICY cash_transactions_read_by_admins_and_cashiers
ON public.cash_transactions
FOR SELECT
USING (
  private.is_active_organization_member(organization_id)
  AND (
    private.has_organization_role(organization_id, 'admin'::public.organization_member_role)
    OR private.has_organization_role(organization_id, 'cashier'::public.organization_member_role)
  )
);

DROP POLICY IF EXISTS cash_disbursements_read_by_participants ON public.cash_disbursements;
CREATE POLICY cash_disbursements_read_by_participants
ON public.cash_disbursements
FOR SELECT
USING (
  private.is_active_organization_member(organization_id)
  AND (
    paid_by = (SELECT auth.uid())
    OR received_by = (SELECT auth.uid())
    OR private.has_organization_role(organization_id, 'admin'::public.organization_member_role)
    OR private.has_organization_role(organization_id, 'cashier'::public.organization_member_role)
  )
);

DROP POLICY IF EXISTS cash_returns_read_participants ON public.cash_returns;
CREATE POLICY cash_returns_read_participants
ON public.cash_returns
FOR SELECT
USING (
  private.is_active_organization_member(organization_id)
  AND (
    received_from = (SELECT auth.uid())
    OR recorded_by = (SELECT auth.uid())
    OR private.has_organization_role(organization_id, 'admin'::public.organization_member_role)
    OR private.has_organization_role(organization_id, 'approver'::public.organization_member_role)
    OR private.has_organization_role(organization_id, 'cashier'::public.organization_member_role)
  )
);

DROP POLICY IF EXISTS cash_allocations_read_participants ON public.cash_allocations;
CREATE POLICY cash_allocations_read_participants
ON public.cash_allocations
FOR SELECT
USING (
  private.is_active_organization_member(organization_id)
  AND (
    employee_id = (SELECT auth.uid())
    OR private.has_organization_role(organization_id, 'admin'::public.organization_member_role)
    OR private.has_organization_role(organization_id, 'approver'::public.organization_member_role)
    OR private.has_organization_role(organization_id, 'cashier'::public.organization_member_role)
  )
);

CREATE POLICY cash_requests_cashier_read
ON public.petty_cash_requests
FOR SELECT
USING (
  private.is_active_organization_member(organization_id)
  AND private.has_organization_role(organization_id, 'cashier'::public.organization_member_role)
  AND status = ANY (ARRAY[
    'approved'::public.cash_request_status,
    'partially_disbursed'::public.cash_request_status,
    'disbursed'::public.cash_request_status,
    'reconciliation_pending'::public.cash_request_status,
    'closed'::public.cash_request_status
  ])
);

CREATE OR REPLACE FUNCTION public.get_cash_account_balance(p_cash_account_id uuid)
RETURNS bigint
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $function$
declare org_id uuid; balance bigint;
begin
  select organization_id into org_id from public.cash_accounts where id = p_cash_account_id;
  if not found or not private.is_active_organization_member(org_id) or not (
      private.has_organization_role(org_id, 'admin'::public.organization_member_role)
      or private.has_organization_role(org_id, 'cashier'::public.organization_member_role)
  ) then
    raise exception 'Only active administrators or cashiers can view cash account balances';
  end if;

  select coalesce(sum(case when direction = 'in' then amount_minor else -amount_minor end), 0)
    into balance
  from public.cash_transactions
  where cash_account_id = p_cash_account_id;

  return balance;
end;
$function$;

CREATE OR REPLACE FUNCTION public.record_cash_disbursement(
  p_request_id uuid,
  p_cash_account_id uuid,
  p_received_by uuid,
  p_amount_minor bigint,
  p_idempotency_key uuid,
  p_reference text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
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
  if p_reference is not null and (length(btrim(p_reference)) = 0 or length(btrim(p_reference)) > 500) then
    raise exception 'Reference must contain between 1 and 500 characters.';
  end if;

  select a.* into v_account
  from public.cash_accounts a
  where a.id = p_cash_account_id
  for update;
  if not found then raise exception 'Cash account does not exist.'; end if;
  if not private.is_active_organization_member(v_account.organization_id)
     or not (
       private.has_organization_role(v_account.organization_id, 'admin'::public.organization_member_role)
       or private.has_organization_role(v_account.organization_id, 'cashier'::public.organization_member_role)
     ) then
    raise exception 'Only active organization administrators or cashiers can disburse cash.';
  end if;
  if not v_account.is_active then raise exception 'The cash account is inactive.'; end if;

  select d.* into v_existing
  from public.cash_disbursements d
  where d.organization_id = v_account.organization_id
    and d.idempotency_key = p_idempotency_key;
  if found then
    if v_existing.request_id <> p_request_id
       or v_existing.cash_account_id <> p_cash_account_id
       or v_existing.received_by <> p_received_by
       or v_existing.amount_minor <> p_amount_minor then
      raise exception 'The idempotency key is already associated with a different disbursement.';
    end if;
    return v_existing.id;
  end if;

  select r.* into v_request
  from public.petty_cash_requests r
  where r.id = p_request_id and r.organization_id = v_account.organization_id
  for update;
  if not found then raise exception 'Request does not exist in this organization.'; end if;
  if v_request.status not in ('approved', 'partially_disbursed') then
    raise exception 'Only approved or partially disbursed requests can receive cash.';
  end if;

  select a.* into v_allocation
  from public.cash_allocations a
  where a.organization_id = v_request.organization_id and a.request_id = v_request.id
  for update;
  if not found then raise exception 'Approved request has no cash allocation.'; end if;
  if v_allocation.status <> 'active' then raise exception 'The cash allocation is not active.'; end if;
  if v_allocation.employee_id <> p_received_by or p_received_by <> v_request.requester_id then
    raise exception 'The recipient must be the employee who owns this allocation.';
  end if;
  if v_allocation.approved_amount_minor <> v_request.amount_minor then
    raise exception 'Allocation amount does not match the approved request. Contact an administrator.';
  end if;

  select coalesce(sum(d.amount_minor), 0) into v_already_disbursed
  from public.cash_disbursements d
  where d.allocation_id = v_allocation.id;
  v_new_total := v_already_disbursed + p_amount_minor;
  if v_new_total > v_allocation.approved_amount_minor then
    raise exception 'Disbursement exceeds the remaining approved amount.';
  end if;

  select coalesce(sum(case when t.direction = 'in' then t.amount_minor else -t.amount_minor end), 0)
    into v_balance
  from public.cash_transactions t
  where t.cash_account_id = v_account.id;
  if v_balance < p_amount_minor then
    raise exception 'The cash account does not have sufficient funds for this disbursement.';
  end if;

  insert into public.cash_disbursements (
    organization_id, request_id, allocation_id, cash_account_id, paid_by, received_by,
    amount_minor, currency_code, idempotency_key, reference
  ) values (
    v_account.organization_id, v_request.id, v_allocation.id, v_account.id, v_user_id, p_received_by,
    p_amount_minor, v_account.currency_code, p_idempotency_key, nullif(btrim(p_reference), '')
  ) returning id into v_disbursement_id;

  insert into public.cash_transactions (
    organization_id, cash_account_id, transaction_type, amount_minor, direction,
    request_id, disbursement_id, created_by, reference
  ) values (
    v_account.organization_id, v_account.id, 'disbursement', p_amount_minor, 'out',
    v_request.id, v_disbursement_id, v_user_id, v_request.request_number
  );

  update public.petty_cash_requests
  set status = case
    when v_new_total = v_allocation.approved_amount_minor then 'disbursed'::public.cash_request_status
    else 'partially_disbursed'::public.cash_request_status
  end
  where id = v_request.id;

  insert into public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) values (
    v_account.organization_id, v_user_id, 'cash_disbursement_recorded', 'cash_disbursement',
    v_disbursement_id,
    jsonb_build_object(
      'request_id', v_request.id,
      'allocation_id', v_allocation.id,
      'amount_minor', p_amount_minor,
      'total_disbursed_minor', v_new_total,
      'approved_amount_minor', v_allocation.approved_amount_minor,
      'remaining_minor', v_allocation.approved_amount_minor - v_new_total
    )
  );

  return v_disbursement_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.record_cash_return(
  p_allocation_id uuid,
  p_cash_account_id uuid,
  p_amount_minor bigint,
  p_reference text,
  p_idempotency_key uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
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
  if p_amount_minor is null or p_amount_minor <= 0 then raise exception 'Return amount must be positive.'; end if;
  if p_idempotency_key is null then raise exception 'An idempotency key is required.'; end if;
  if p_reference is null or length(btrim(p_reference)) = 0 or length(btrim(p_reference)) > 200 then raise exception 'A valid return reference is required.'; end if;

  select a.* into v_allocation from public.cash_allocations a where a.id = p_allocation_id for update;
  if not found then raise exception 'Cash allocation does not exist.'; end if;
  if not private.is_active_organization_member(v_allocation.organization_id)
     or not (
       private.has_organization_role(v_allocation.organization_id, 'admin'::public.organization_member_role)
       or private.has_organization_role(v_allocation.organization_id, 'cashier'::public.organization_member_role)
     ) then
    raise exception 'Only an active organization administrator or cashier can record cash returns.';
  end if;
  if v_allocation.status <> 'active' then raise exception 'Cash allocation is not active.'; end if;

  select ca.* into v_account from public.cash_accounts ca where ca.id = p_cash_account_id and ca.organization_id = v_allocation.organization_id for update;
  if not found or not v_account.is_active then raise exception 'Active cash account does not exist in this organization.'; end if;

  select cr.* into v_existing from public.cash_returns cr where cr.organization_id = v_allocation.organization_id and cr.idempotency_key = p_idempotency_key;
  if found then
    if v_existing.allocation_id <> p_allocation_id or v_existing.cash_account_id <> p_cash_account_id or v_existing.amount_minor <> p_amount_minor or v_existing.reference <> btrim(p_reference) then
      raise exception 'Idempotency key is already used for a different cash return.';
    end if;
    return v_existing.id;
  end if;

  select er.* into v_report from public.expense_reports er where er.allocation_id = v_allocation.id for update;
  if not found or v_report.status <> 'approved' then raise exception 'An approved expense report is required before recording a cash return.'; end if;

  select coalesce(sum(d.amount_minor), 0) into v_disbursed from public.cash_disbursements d where d.allocation_id = v_allocation.id;
  select coalesce(sum(cr.amount_minor), 0) into v_returned from public.cash_returns cr where cr.allocation_id = v_allocation.id;
  v_remaining := v_disbursed - v_report.total_minor - v_returned;
  if v_remaining < 0 or p_amount_minor > v_remaining then raise exception 'Cash return exceeds the remaining unreconciled disbursed amount.'; end if;

  insert into public.cash_returns(
    organization_id, allocation_id, expense_report_id, cash_account_id, received_from, recorded_by,
    amount_minor, currency_code, reference, idempotency_key
  )
  values (
    v_allocation.organization_id, v_allocation.id, v_report.id, v_account.id,
    v_allocation.employee_id, v_user_id, p_amount_minor, v_account.currency_code,
    btrim(p_reference), p_idempotency_key
  ) returning id into v_return_id;

  insert into public.cash_transactions(
    organization_id, cash_account_id, transaction_type, amount_minor, direction,
    request_id, expense_report_id, created_by, reference, description
  )
  values (
    v_allocation.organization_id, v_account.id, 'cash_return', p_amount_minor, 'in',
    v_allocation.request_id, v_report.id, v_user_id, btrim(p_reference),
    'Cash returned against approved allocation expenses.'
  ) returning id into v_transaction_id;

  update public.expense_reports set returned_cash_minor = v_returned + p_amount_minor where id = v_report.id;
  insert into public.audit_logs(organization_id, actor_id, action, entity_type, entity_id, metadata)
  values (
    v_allocation.organization_id, v_user_id, 'cash_return_recorded', 'cash_return', v_return_id,
    jsonb_build_object(
      'allocation_id', v_allocation.id,
      'expense_report_id', v_report.id,
      'cash_transaction_id', v_transaction_id,
      'amount_minor', p_amount_minor,
      'currency_code', v_account.currency_code,
      'reference', btrim(p_reference)
    )
  );
  return v_return_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.record_cash_return(
  p_report_id uuid,
  p_amount_minor bigint,
  p_reference text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
  v_report public.expense_reports%rowtype;
  v_disbursement public.cash_disbursements%rowtype;
  v_transaction_id uuid;
  v_remaining bigint;
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;
  if p_amount_minor is null or p_amount_minor <= 0
     or p_reference is null or length(btrim(p_reference)) = 0
     or length(btrim(p_reference)) > 200 then
    raise exception 'A positive return amount and reference are required.';
  end if;

  select report.* into v_report
  from public.expense_reports as report
  where report.id = p_report_id
  for update;
  if not found or (
    v_report.submitted_by <> v_user_id
    and not private.has_organization_role(v_report.organization_id, 'admin'::public.organization_member_role)
    and not private.has_organization_role(v_report.organization_id, 'cashier'::public.organization_member_role)
  ) then
    raise exception 'Expense report does not exist or is not accessible.';
  end if;
  if v_report.status <> 'approved' then
    raise exception 'Cash can be returned only after expense review approval.';
  end if;

  select disbursement.* into v_disbursement
  from public.cash_disbursements as disbursement
  where disbursement.id = v_report.disbursement_id
  for update;
  v_remaining := v_disbursement.amount_minor - v_report.total_minor - v_report.returned_cash_minor;
  if p_amount_minor > v_remaining then
    raise exception 'Cash return exceeds the remaining unreconciled amount.';
  end if;

  insert into public.cash_transactions (
    organization_id, cash_account_id, transaction_type, amount_minor, direction,
    request_id, expense_report_id, created_by, reference, description
  )
  select
    v_disbursement.organization_id, v_disbursement.cash_account_id,
    'cash_return', p_amount_minor, 'in', request.id, v_report.id,
    v_user_id, btrim(p_reference), 'Cash returned against reviewed expenses.'
  from public.petty_cash_requests as request
  where request.id = (
    select request_id from public.cash_disbursements where id = v_disbursement.id
  )
  returning id into v_transaction_id;

  update public.expense_reports
  set returned_cash_minor = returned_cash_minor + p_amount_minor
  where id = v_report.id;

  insert into public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  )
  values (
    v_report.organization_id, v_user_id, 'cash_return_recorded',
    'expense_report', v_report.id,
    jsonb_build_object('amount_minor', p_amount_minor, 'reference', btrim(p_reference))
  );
  return v_transaction_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.close_cash_allocation(p_allocation_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); a public.cash_allocations%rowtype; r public.petty_cash_requests%rowtype; e public.expense_reports%rowtype; d bigint; c bigint;
begin
  if u is null then raise exception 'Authentication required'; end if;
  select * into a from public.cash_allocations where id = p_allocation_id for update;
  if not found or not private.is_active_organization_member(a.organization_id) or not (
      private.has_organization_role(a.organization_id, 'admin'::public.organization_member_role)
      or private.has_organization_role(a.organization_id, 'cashier'::public.organization_member_role)
  ) then raise exception 'Admin or cashier access required'; end if;
  if a.status not in ('active', 'reconciliation_pending') then raise exception 'Open allocation not found'; end if;

  select * into r from public.petty_cash_requests where id = a.request_id for update;
  select coalesce(sum(amount_minor),0) into d from public.cash_disbursements where allocation_id = a.id;
  if d + a.released_amount_minor <> a.approved_amount_minor then raise exception 'Allocation must be fully disbursed or have its remainder explicitly released'; end if;

  select * into e from public.expense_reports where allocation_id = a.id for update;
  if not found or e.status <> 'approved' then raise exception 'Approved expense report required'; end if;

  select coalesce(sum(amount_minor),0) into c from public.cash_returns where allocation_id = a.id;
  if d - e.total_minor - c <> 0 then raise exception 'Allocation has an unreconciled balance'; end if;

  update public.cash_allocations set status = 'closed', closed_at = now() where id = a.id;
  update public.petty_cash_requests set status = 'closed' where id = r.id;
  insert into public.audit_logs (organization_id, actor_id, action, entity_type, entity_id, metadata)
  values (r.organization_id, u, 'cash_allocation_closed', 'cash_allocation', a.id,
    jsonb_build_object('request_id', r.id, 'disbursed_minor', d, 'approved_expenses_minor', e.total_minor,
      'returned_minor', c, 'released_minor', a.released_amount_minor, 'currency_code', r.currency_code));
  return true;
end;
$function$;

CREATE OR REPLACE FUNCTION public.close_cash_request(p_request_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare allocation_id uuid;
begin
  select id into allocation_id from public.cash_allocations where request_id = p_request_id;
  if allocation_id is null then raise exception 'Cash allocation does not exist for this request'; end if;
  return public.close_cash_allocation(allocation_id);
end;
$function$;

CREATE OR REPLACE FUNCTION public.release_cash_allocation_remainder(p_allocation_id uuid, p_reason text)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
  v_allocation public.cash_allocations%rowtype;
  v_disbursed bigint;
  v_release bigint;
begin
  if v_user_id is null then raise exception 'Authentication is required.'; end if;
  if p_reason is null or length(btrim(p_reason)) < 5 or length(btrim(p_reason)) > 500 then raise exception 'A release reason of 5 to 500 characters is required.'; end if;

  select a.* into v_allocation from public.cash_allocations a where a.id = p_allocation_id for update;
  if not found or not private.is_active_organization_member(v_allocation.organization_id) or not (
      private.has_organization_role(v_allocation.organization_id, 'admin'::public.organization_member_role)
      or private.has_organization_role(v_allocation.organization_id, 'cashier'::public.organization_member_role)
  ) then raise exception 'Only an active organization administrator or cashier can release an allocation remainder.'; end if;
  if v_allocation.status <> 'active' then raise exception 'Cash allocation is not active.'; end if;

  select coalesce(sum(d.amount_minor),0) into v_disbursed from public.cash_disbursements d where d.allocation_id = v_allocation.id;
  v_release := v_allocation.approved_amount_minor - v_disbursed - v_allocation.released_amount_minor;
  if v_release < 0 then raise exception 'Disbursed amount exceeds the approved allocation.'; end if;
  if v_release = 0 then return 0; end if;

  update public.cash_allocations set released_amount_minor = released_amount_minor + v_release, release_reason = btrim(p_reason) where id = v_allocation.id;
  insert into public.audit_logs(organization_id, actor_id, action, entity_type, entity_id, metadata)
  values (v_allocation.organization_id, v_user_id, 'cash_allocation_remainder_released', 'cash_allocation', v_allocation.id,
    jsonb_build_object('released_amount_minor', v_release, 'currency_code', (select currency_code from public.organizations where id = v_allocation.organization_id), 'reason', btrim(p_reason)));
  return v_release;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_cash_request_reconciliation(p_request_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); r public.petty_cash_requests%rowtype; a public.cash_allocations%rowtype; e public.expense_reports%rowtype; cur text; d bigint; c bigint; reported bigint; approved_expenses bigint; pending_expenses bigint; held bigint; unaccounted bigint;
begin
  if u is null then raise exception 'Authentication is required'; end if;
  select * into r from public.petty_cash_requests where id = p_request_id;
  if not found or not private.is_active_organization_member(r.organization_id) or not (
      r.requester_id = u
      or private.has_organization_role(r.organization_id, 'admin'::public.organization_member_role)
      or private.has_organization_role(r.organization_id, 'approver'::public.organization_member_role)
      or private.has_organization_role(r.organization_id, 'cashier'::public.organization_member_role)
  ) then raise exception 'Request does not exist or is not accessible'; end if;

  select currency_code into cur from public.organizations where id = r.organization_id;
  select * into a from public.cash_allocations where request_id = r.id;
  if a.id is null then
    return jsonb_build_object(
      'request_id', r.id, 'currency_code', cur, 'approved_minor', r.amount_minor,
      'disbursed_minor', 0, 'not_yet_issued_minor', r.amount_minor, 'reported_expenses_minor', 0,
      'approved_expenses_minor', 0, 'pending_expenses_minor', 0, 'returned_minor', 0,
      'currently_held_minor', 0, 'unaccounted_minor', 0, 'balanced', false, 'expense_report_status', null
    );
  end if;

  select coalesce(sum(amount_minor),0) into d from public.cash_disbursements where allocation_id = a.id;
  select coalesce(sum(amount_minor),0) into c from public.cash_returns where allocation_id = a.id;
  select * into e from public.expense_reports where allocation_id = a.id;
  reported := coalesce(e.total_minor, 0);
  approved_expenses := case when e.status='approved' then reported else 0 end;
  pending_expenses := case when e.status in ('submitted', 'returned_for_correction') then reported else 0 end;
  held := greatest(d - reported - c, 0);
  unaccounted := d - approved_expenses - c;

  return jsonb_build_object(
    'request_id', r.id, 'request_number', r.request_number, 'allocation_id', a.id, 'allocation_status', a.status,
    'currency_code', cur, 'approved_minor', a.approved_amount_minor, 'disbursed_minor', d, 'released_minor', a.released_amount_minor,
    'not_yet_issued_minor', greatest(a.approved_amount_minor - d - a.released_amount_minor, 0),
    'reported_expenses_minor', reported, 'approved_expenses_minor', approved_expenses, 'pending_expenses_minor', pending_expenses,
    'returned_minor', c, 'currently_held_minor', held, 'overreported_minor', greatest(reported - d - c, 0),
    'unaccounted_minor', unaccounted, 'expense_report_status', e.status,
    'balanced', (e.status = 'approved' and held = 0 and unaccounted = 0 and d + a.released_amount_minor = a.approved_amount_minor)
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_cash_allocation_details(p_allocation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $function$
declare u uuid:=auth.uid(); a public.cash_allocations%rowtype; r public.petty_cash_requests%rowtype; e public.expense_reports%rowtype; cur text; d bigint; c bigint; ds jsonb; cs jsonb; ls jsonb;
begin
  if u is null then raise exception 'Authentication required'; end if;
  select * into a from public.cash_allocations where id = p_allocation_id;
  if not found or not private.is_active_organization_member(a.organization_id) or not (
      a.employee_id = u
      or private.has_organization_role(a.organization_id, 'admin'::public.organization_member_role)
      or private.has_organization_role(a.organization_id, 'approver'::public.organization_member_role)
      or private.has_organization_role(a.organization_id, 'cashier'::public.organization_member_role)
  ) then raise exception 'Allocation does not exist or is not accessible'; end if;

  select * into r from public.petty_cash_requests where id = a.request_id;
  select currency_code into cur from public.organizations where id = a.organization_id;
  select * into e from public.expense_reports where allocation_id = a.id;
  select coalesce(sum(amount_minor),0) into d from public.cash_disbursements where allocation_id = a.id;
  select coalesce(sum(amount_minor),0) into c from public.cash_returns where allocation_id = a.id;
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'amount_minor', x.amount_minor, 'currency_code', x.currency_code, 'paid_at', x.paid_at, 'paid_by', x.paid_by, 'received_by', x.received_by, 'cash_account_id', x.cash_account_id, 'reference', x.reference, 'acknowledged_at', x.acknowledged_at, 'acknowledgement_method', x.acknowledgement_method) order by x.paid_at), '[]'::jsonb) into ds from public.cash_disbursements x where x.allocation_id = a.id;
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'amount_minor', x.amount_minor, 'reference', x.reference, 'received_at', x.received_at, 'cash_account_id', x.cash_account_id, 'received_from', x.received_from, 'recorded_by', x.recorded_by) order by x.received_at), '[]'::jsonb) into cs from public.cash_returns x where x.allocation_id = a.id;
  if e.id is null then
    ls := '[]'::jsonb;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'category', x.category, 'description', x.description, 'amount_minor', x.amount_minor, 'expense_date', x.expense_date, 'merchant', x.merchant) order by x.expense_date, x.created_at), '[]'::jsonb) into ls from public.expense_lines x where x.expense_report_id = e.id;
  end if;

  return jsonb_build_object(
    'allocation', jsonb_build_object('id', a.id, 'status', a.status, 'approved_minor', a.approved_amount_minor, 'released_minor', a.released_amount_minor, 'release_reason', a.release_reason, 'created_at', a.created_at, 'closed_at', a.closed_at),
    'request', jsonb_build_object('id', r.id, 'request_number', r.request_number, 'purpose', r.purpose, 'category', r.category, 'status', r.status, 'needed_by', r.needed_by),
    'currency_code', cur,
    'totals', jsonb_build_object('disbursed_minor', d, 'not_yet_issued_minor', greatest(a.approved_amount_minor - d - a.released_amount_minor, 0), 'expenses_minor', coalesce(e.total_minor, 0), 'returned_minor', c, 'currently_held_minor', greatest(d - coalesce(e.total_minor, 0) - c, 0), 'overreported_minor', greatest(coalesce(e.total_minor, 0) - d - c, 0)),
    'disbursements', ds,
    'expense_report', case when e.id is null then null else jsonb_build_object('id', e.id, 'status', e.status, 'total_minor', e.total_minor, 'returned_cash_minor', e.returned_cash_minor, 'submitted_at', e.submitted_at, 'reviewed_at', e.reviewed_at, 'reviewed_by', e.reviewed_by, 'review_comments', e.review_comments, 'lines', ls) end,
    'cash_returns', cs
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_employee_cash_wallet(p_organization_id uuid, p_employee_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO ''
AS $function$
declare u uuid := auth.uid(); emp uuid := coalesce(p_employee_id, auth.uid()); cur text; allocations jsonb; totals jsonb;
begin
  if u is null then raise exception 'Authentication required'; end if;
  if not private.is_active_organization_member(p_organization_id) then raise exception 'Active organization membership required'; end if;
  if emp <> u and not (
      private.has_organization_role(p_organization_id, 'admin'::public.organization_member_role)
      or private.has_organization_role(p_organization_id, 'approver'::public.organization_member_role)
  ) then
    raise exception 'You can only view your own wallet';
  end if;

  select currency_code into cur from public.organizations where id = p_organization_id;
  select coalesce(jsonb_agg(jsonb_build_object(
    'allocation_id', a.id,
    'request_id', r.id,
    'request_number', r.request_number,
    'purpose', r.purpose,
    'status', r.status,
    'approved_minor', a.approved_amount_minor,
    'disbursed_minor', coalesce((select sum(amount_minor) from public.cash_disbursements where allocation_id = a.id), 0),
    'reported_expenses_minor', coalesce((select total_minor from public.expense_reports where allocation_id = a.id), 0),
    'returned_minor', coalesce((select sum(amount_minor) from public.cash_returns where allocation_id = a.id), 0),
    'not_yet_issued_minor', greatest(a.approved_amount_minor - coalesce((select sum(amount_minor) from public.cash_disbursements where allocation_id = a.id), 0) - a.released_amount_minor, 0),
    'currency_code', cur
  ) order by a.created_at desc), '[]'::jsonb) into allocations
  from public.cash_allocations a
  join public.petty_cash_requests r on r.id = a.request_id
  where a.organization_id = p_organization_id
    and a.employee_id = emp;

  select jsonb_build_object(
    'currently_held_minor', coalesce((select sum(case when direction = 'in' then amount_minor else -amount_minor end) from public.cash_transactions t join public.cash_accounts ca on ca.id = t.cash_account_id where ca.organization_id = p_organization_id and ca.custodian_id = emp), 0),
    'disbursed_minor', coalesce((select sum(cd.amount_minor) from public.cash_disbursements cd join public.cash_allocations a2 on a2.id = cd.allocation_id where a2.organization_id = p_organization_id and a2.employee_id = emp), 0),
    'reported_expenses_minor', coalesce((select sum(er.total_minor) from public.expense_reports er where er.organization_id = p_organization_id and er.submitted_by = emp), 0),
    'not_yet_issued_minor', coalesce((select sum(greatest(a3.approved_amount_minor - coalesce((select sum(amount_minor) from public.cash_disbursements where allocation_id = a3.id), 0) - a3.released_amount_minor, 0)) from public.cash_allocations a3 where a3.organization_id = p_organization_id and a3.employee_id = emp), 0),
    'currency_code', cur
  ) into totals;

  return jsonb_build_object('allocations', allocations, 'currency_code', cur, 'totals', totals);
end;
$function$;
