CREATE OR REPLACE FUNCTION public.update_cash_account(
  p_cash_account_id uuid,
  p_name text,
  p_custodian_id uuid DEFAULT NULL::uuid,
  p_is_active boolean DEFAULT NULL::boolean
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_account public.cash_accounts%rowtype;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;

  IF p_name IS NULL OR length(btrim(p_name)) = 0 OR length(btrim(p_name)) > 100 THEN
    RAISE EXCEPTION 'Cash account name must contain between 1 and 100 characters.';
  END IF;

  SELECT account.* INTO v_account
  FROM public.cash_accounts AS account
  WHERE account.id = p_cash_account_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cash account does not exist.';
  END IF;

  IF NOT private.is_active_organization_member(v_account.organization_id)
     OR NOT private.has_organization_role(
       v_account.organization_id,
       'admin'::public.organization_member_role
     ) THEN
    RAISE EXCEPTION 'Only active organization administrators can update cash accounts.';
  END IF;

  IF v_account.is_active
     AND p_is_active IS FALSE
     AND (
       EXISTS (
         SELECT 1
         FROM public.cash_transactions AS txn
         WHERE txn.cash_account_id = p_cash_account_id
           AND txn.transaction_type <> 'opening_balance'::public.cash_transaction_type
       )
       OR EXISTS (
         SELECT 1
         FROM public.cash_disbursements AS disbursement
         WHERE disbursement.cash_account_id = p_cash_account_id
       )
       OR EXISTS (
         SELECT 1
         FROM public.cash_returns AS cash_return
         WHERE cash_return.cash_account_id = p_cash_account_id
       )
     ) THEN
    RAISE EXCEPTION 'This cash account has financial activity beyond its opening balance and must remain active. It cannot be deactivated or deleted.';
  END IF;

  IF p_custodian_id IS NOT NULL AND NOT EXISTS (
    SELECT 1
    FROM public.organization_members AS member
    WHERE member.organization_id = v_account.organization_id
      AND member.user_id = p_custodian_id
      AND member.is_active
  ) THEN
    RAISE EXCEPTION 'Cash account custodian must be an active organization member.';
  END IF;

  UPDATE public.cash_accounts
  SET name = btrim(p_name),
      custodian_id = p_custodian_id,
      is_active = coalesce(p_is_active, is_active),
      updated_at = now()
  WHERE id = p_cash_account_id;

  INSERT INTO public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) VALUES (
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

  RETURN p_cash_account_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.delete_cash_account(p_cash_account_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_account public.cash_accounts%rowtype;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;

  SELECT account.* INTO v_account
  FROM public.cash_accounts AS account
  WHERE account.id = p_cash_account_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cash account does not exist.';
  END IF;

  IF NOT private.is_active_organization_member(v_account.organization_id)
     OR NOT private.has_organization_role(
       v_account.organization_id,
       'admin'::public.organization_member_role
     ) THEN
    RAISE EXCEPTION 'Only active organization administrators can delete cash accounts.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.cash_transactions AS txn
    WHERE txn.cash_account_id = p_cash_account_id
      AND txn.transaction_type <> 'opening_balance'::public.cash_transaction_type
  )
     OR EXISTS (
       SELECT 1
       FROM public.cash_disbursements AS disbursement
       WHERE disbursement.cash_account_id = p_cash_account_id
     )
     OR EXISTS (
       SELECT 1
       FROM public.cash_returns AS cash_return
       WHERE cash_return.cash_account_id = p_cash_account_id
     ) THEN
    RAISE EXCEPTION 'This cash account has financial activity beyond its opening balance and cannot be deactivated or deleted. Reactivate it if it is already inactive.';
  END IF;

  IF v_account.is_active THEN
    RAISE EXCEPTION 'Deactivate the cash account before deleting it.';
  END IF;

  INSERT INTO public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) VALUES (
    v_account.organization_id, v_user_id, 'cash_account_deleted', 'cash_account', p_cash_account_id,
    jsonb_build_object('name', v_account.name, 'currency_code', v_account.currency_code)
  );

  DELETE FROM public.cash_accounts
  WHERE id = p_cash_account_id;

  RETURN true;
END;
$function$;
