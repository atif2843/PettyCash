CREATE OR REPLACE FUNCTION public.delete_cash_account(p_cash_account_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_account public.cash_accounts%rowtype;
  v_opening_balance_transactions jsonb;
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

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'transaction_id', txn.id,
        'amount_minor', txn.amount_minor,
        'reference', txn.reference,
        'created_at', txn.created_at
      )
      ORDER BY txn.created_at
    ),
    '[]'::jsonb
  )
  INTO v_opening_balance_transactions
  FROM public.cash_transactions AS txn
  WHERE txn.cash_account_id = p_cash_account_id
    AND txn.transaction_type = 'opening_balance'::public.cash_transaction_type;

  INSERT INTO public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  ) VALUES (
    v_account.organization_id, v_user_id, 'cash_account_deleted', 'cash_account', p_cash_account_id,
    jsonb_build_object(
      'name', v_account.name,
      'currency_code', v_account.currency_code,
      'removed_opening_balance_transactions', v_opening_balance_transactions
    )
  );

  DELETE FROM public.cash_transactions
  WHERE cash_account_id = p_cash_account_id
    AND transaction_type = 'opening_balance'::public.cash_transaction_type;

  DELETE FROM public.cash_accounts
  WHERE id = p_cash_account_id;

  RETURN true;
END;
$function$;
