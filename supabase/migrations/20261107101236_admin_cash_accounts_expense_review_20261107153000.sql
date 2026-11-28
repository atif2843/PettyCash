-- Cashly: Admin cash account management and organization expense review.
-- Financial writes remain behind SECURITY DEFINER RPCs with explicit role checks.

-- -----------------------------------------------------------------------------
-- Admin cash account editing, activation/deactivation, and safe deletion.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.update_cash_account(
  p_cash_account_id uuid,
  p_name text,
  p_custodian_id uuid DEFAULT NULL,
  p_is_active boolean DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
  v_account public.cash_accounts%rowtype;
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;

  if p_name is null or length(btrim(p_name)) = 0 or length(btrim(p_name)) > 100 then
    raise exception 'Cash account name must contain between 1 and 100 characters.';
  end if;

  select account.* into v_account
  from public.cash_accounts account
  where account.id = p_cash_account_id
  for update;

  if not found then
    raise exception 'Cash account does not exist.';
  end if;

  if not private.is_active_organization_member(v_account.organization_id)
     or not private.has_organization_role(v_account.organization_id, 'admin'::public.organization_member_role) then
    raise exception 'Only active organization administrators can update cash accounts.';
  end if;

  if p_custodian_id is not null and not exists (
    select 1
    from public.organization_members member
    where member.organization_id = v_account.organization_id
      and member.user_id = p_custodian_id
      and member.is_active
  ) then
    raise exception 'Cash account custodian must be an active organization member.';
  end if;

  update public.cash_accounts
  set name = btrim(p_name),
      custodian_id = p_custodian_id,
      is_active = coalesce(p_is_active, is_active),
      updated_at = now()
  where id = p_cash_account_id;

  insert into public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) values (
    v_account.organization_id, v_user_id, 'cash_account_updated', 'cash_account', p_cash_account_id,
    jsonb_build_object(
      'old_name', v_account.name,
      'new_name', btrim(p_name),
      'old_custodian_id', v_account.custodian_id,
      'new_custodian_id', p_custodian_id,
      'old_is_active', v_account.is_active,
      'new_is_active', coalesce(p_is_active, v_account.is_active)
    )
  );

  return p_cash_account_id;
end;
$function$;

CREATE OR REPLACE FUNCTION public.delete_cash_account(p_cash_account_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
  v_account public.cash_accounts%rowtype;
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;

  select account.* into v_account
  from public.cash_accounts account
  where account.id = p_cash_account_id
  for update;

  if not found then
    raise exception 'Cash account does not exist.';
  end if;

  if not private.is_active_organization_member(v_account.organization_id)
     or not private.has_organization_role(v_account.organization_id, 'admin'::public.organization_member_role) then
    raise exception 'Only active organization administrators can delete cash accounts.';
  end if;

  if v_account.is_active then
    raise exception 'Deactivate the cash account before deleting it.';
  end if;

  if exists (select 1 from public.cash_transactions t where t.cash_account_id = p_cash_account_id)
     or exists (select 1 from public.cash_disbursements d where d.cash_account_id = p_cash_account_id)
     or exists (select 1 from public.cash_returns r where r.cash_account_id = p_cash_account_id) then
    raise exception 'This cash account has financial history and cannot be deleted. Deactivate it instead.';
  end if;

  insert into public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) values (
    v_account.organization_id, v_user_id, 'cash_account_deleted', 'cash_account', p_cash_account_id,
    jsonb_build_object('name', v_account.name, 'currency_code', v_account.currency_code)
  );

  delete from public.cash_accounts where id = p_cash_account_id;
  return true;
end;
$function$;

-- Keep the funding RPC Admin-only and ensure opening balance can only be recorded
-- before any other ledger entry exists for the account.
CREATE OR REPLACE FUNCTION public.record_cash_account_transaction(
  p_cash_account_id uuid,
  p_transaction_type public.cash_transaction_type,
  p_amount_minor bigint,
  p_reference text,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
  v_account public.cash_accounts%rowtype;
  v_transaction_id uuid;
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;

  select account.* into v_account
  from public.cash_accounts account
  where account.id = p_cash_account_id
  for update;

  if not found then
    raise exception 'Cash account does not exist.';
  end if;

  if not private.is_active_organization_member(v_account.organization_id)
     or not private.has_organization_role(v_account.organization_id, 'admin'::public.organization_member_role) then
    raise exception 'Only active organization administrators can fund cash accounts.';
  end if;

  if not v_account.is_active then
    raise exception 'The cash account is inactive.';
  end if;

  if p_transaction_type not in ('opening_balance', 'replenishment')
     or p_amount_minor is null or p_amount_minor <= 0
     or p_reference is null or length(btrim(p_reference)) = 0
     or length(btrim(p_reference)) > 200 then
    raise exception 'A positive amount, valid funding type, and reference are required.';
  end if;

  if p_description is not null and length(btrim(p_description)) > 500 then
    raise exception 'Description cannot exceed 500 characters.';
  end if;

  if p_transaction_type = 'opening_balance' and exists (
    select 1 from public.cash_transactions t where t.cash_account_id = p_cash_account_id
  ) then
    raise exception 'Opening balance has already been recorded. Use replenishment instead.';
  end if;

  insert into public.cash_transactions (
    organization_id, cash_account_id, transaction_type, amount_minor, direction,
    reference, description, created_by
  ) values (
    v_account.organization_id, v_account.id, p_transaction_type, p_amount_minor, 'in',
    btrim(p_reference), nullif(btrim(p_description), ''), v_user_id
  ) returning id into v_transaction_id;

  insert into public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) values (
    v_account.organization_id, v_user_id, 'cash_account_funded', 'cash_transaction',
    v_transaction_id,
    jsonb_build_object(
      'cash_account_id', v_account.id,
      'transaction_type', p_transaction_type,
      'amount_minor', p_amount_minor,
      'reference', btrim(p_reference)
    )
  );

  return v_transaction_id;
end;
$function$;

-- -----------------------------------------------------------------------------
-- Expense review queue: expose only report data and submitter display name.
-- Approvers do not need broad SELECT access to profiles (which also contains
-- email/phone fields) to review reports.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_expense_review_queue(p_organization_id uuid)
RETURNS TABLE (
  id uuid,
  organization_id uuid,
  submitted_by uuid,
  submitter_name text,
  allocation_id uuid,
  status public.expense_report_status,
  total_minor bigint,
  submitted_at timestamptz,
  created_at timestamptz,
  reviewed_at timestamptz,
  review_comments text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;

  if not private.is_active_organization_member(p_organization_id)
     or not (
       private.has_organization_role(p_organization_id, 'admin'::public.organization_member_role)
       or private.has_organization_role(p_organization_id, 'approver'::public.organization_member_role)
     ) then
    raise exception 'Only organization administrators and approvers can review organization expenses.';
  end if;

  return query
  select
    report.id,
    report.organization_id,
    report.submitted_by,
    coalesce(profile.full_name, 'Employee')::text,
    report.allocation_id,
    report.status,
    report.total_minor,
    report.submitted_at,
    report.created_at,
    report.reviewed_at,
    report.review_comments
  from public.expense_reports report
  left join public.profiles profile on profile.id = report.submitted_by
  where report.organization_id = p_organization_id
    and report.status <> 'draft'::public.expense_report_status
  order by coalesce(report.submitted_at, report.created_at) desc;
end;
$function$;

-- Extend the existing review RPC to Approvers and persist reviewer comments.
-- Submitted reports are the only reports that can receive a review decision.
CREATE OR REPLACE FUNCTION public.review_expense_report(
  p_report_id uuid,
  p_decision public.expense_report_status,
  p_comments text DEFAULT NULL
)
RETURNS public.expense_report_status
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
declare
  v_user_id uuid := (select auth.uid());
  v_report public.expense_reports%rowtype;
  v_disbursed_minor bigint;
begin
  if v_user_id is null then
    raise exception 'Authentication is required.';
  end if;

  if p_decision not in (
    'approved'::public.expense_report_status,
    'rejected'::public.expense_report_status,
    'returned_for_correction'::public.expense_report_status
  ) then
    raise exception 'Expense review decision is invalid.';
  end if;

  if p_comments is not null and length(btrim(p_comments)) > 2000 then
    raise exception 'Review comments cannot exceed 2000 characters.';
  end if;

  if p_decision in (
    'rejected'::public.expense_report_status,
    'returned_for_correction'::public.expense_report_status
  ) and nullif(btrim(p_comments), '') is null then
    raise exception 'A comment is required when rejecting or returning an expense report.';
  end if;

  select report.* into v_report
  from public.expense_reports report
  where report.id = p_report_id
  for update;

  if not found then
    raise exception 'Expense report does not exist.';
  end if;

  if not private.is_active_organization_member(v_report.organization_id)
     or not (
       private.has_organization_role(v_report.organization_id, 'admin'::public.organization_member_role)
       or private.has_organization_role(v_report.organization_id, 'approver'::public.organization_member_role)
     ) then
    raise exception 'Only active organization administrators and approvers can review expenses.';
  end if;

  if v_report.status <> 'submitted'::public.expense_report_status then
    raise exception 'Only submitted expense reports can be reviewed.';
  end if;

  if v_report.submitted_by = v_user_id then
    raise exception 'You cannot review your own expense report.';
  end if;

  select coalesce(sum(disbursement.amount_minor), 0)
  into v_disbursed_minor
  from public.cash_disbursements disbursement
  where disbursement.allocation_id = v_report.allocation_id
    and disbursement.organization_id = v_report.organization_id;

  if p_decision = 'approved'::public.expense_report_status
     and v_report.total_minor > v_disbursed_minor then
    raise exception 'Approved expenses cannot exceed the total cash disbursed for this allocation.';
  end if;

  update public.expense_reports
  set status = p_decision,
      reviewed_by = v_user_id,
      reviewed_at = now(),
      review_comments = nullif(btrim(p_comments), '')
  where id = p_report_id;

  insert into public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) values (
    v_report.organization_id, v_user_id, 'expense_report_reviewed',
    'expense_report', p_report_id,
    jsonb_build_object(
      'decision', p_decision,
      'comments', nullif(btrim(p_comments), ''),
      'total_minor', v_report.total_minor,
      'disbursed_minor', v_disbursed_minor
    )
  );

  return p_decision;
end;
$function$;

-- Explicitly limit execution of the new privileged functions to signed-in users.
REVOKE ALL ON FUNCTION public.update_cash_account(uuid, text, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_cash_account(uuid, text, uuid, boolean) TO authenticated;

REVOKE ALL ON FUNCTION public.delete_cash_account(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_cash_account(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.get_expense_review_queue(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_expense_review_queue(uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.review_expense_report(uuid, public.expense_report_status, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_expense_report(uuid, public.expense_report_status, text) TO authenticated;

REVOKE ALL ON FUNCTION public.record_cash_account_transaction(uuid, public.cash_transaction_type, bigint, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_cash_account_transaction(uuid, public.cash_transaction_type, bigint, text, text) TO authenticated;

-- Keep existing account-management RPCs callable only by authenticated clients;
-- each function still performs its own organization-role validation.
REVOKE ALL ON FUNCTION public.create_cash_account(uuid, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_cash_account(uuid, text, uuid) TO authenticated;

REVOKE ALL ON FUNCTION public.get_cash_account_balance(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_cash_account_balance(uuid) TO authenticated;;
