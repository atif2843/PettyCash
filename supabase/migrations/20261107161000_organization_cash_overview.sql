CREATE OR REPLACE FUNCTION public.get_organization_cash_overview(
  p_organization_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_currency text;
  v_held bigint;
  v_disbursed bigint;
  v_expenses bigint;
  v_available bigint;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;
  IF NOT private.is_active_organization_member(p_organization_id)
     OR NOT (
       private.has_organization_role(p_organization_id, 'admin'::public.organization_member_role)
       OR private.has_organization_role(p_organization_id, 'cashier'::public.organization_member_role)
     ) THEN
    RAISE EXCEPTION 'Only organization administrators and cashiers can view organization cash totals.';
  END IF;

  SELECT o.currency_code
  INTO v_currency
  FROM public.organizations o
  WHERE o.id = p_organization_id;

  SELECT coalesce(sum(
    CASE WHEN t.direction = 'in' THEN t.amount_minor ELSE -t.amount_minor END
  ), 0)
  INTO v_held
  FROM public.cash_transactions t
  JOIN public.cash_accounts ca ON ca.id = t.cash_account_id
  WHERE ca.organization_id = p_organization_id
    AND ca.is_active;

  SELECT coalesce(sum(d.amount_minor), 0)
  INTO v_disbursed
  FROM public.cash_disbursements d
  JOIN public.cash_allocations a ON a.id = d.allocation_id
  WHERE a.organization_id = p_organization_id;

  SELECT coalesce(sum(er.total_minor), 0)
  INTO v_expenses
  FROM public.expense_reports er
  WHERE er.organization_id = p_organization_id;

  SELECT coalesce(sum(greatest(
    a.approved_amount_minor
    - coalesce((
      SELECT sum(d.amount_minor)
      FROM public.cash_disbursements d
      WHERE d.allocation_id = a.id
    ), 0)
    - a.released_amount_minor,
    0
  )), 0)
  INTO v_available
  FROM public.cash_allocations a
  WHERE a.organization_id = p_organization_id;

  RETURN jsonb_build_object(
    'currency_code', v_currency,
    'totals', jsonb_build_object(
      'currently_held_minor', v_held,
      'disbursed_minor', v_disbursed,
      'reported_expenses_minor', v_expenses,
      'not_yet_issued_minor', v_available
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_organization_cash_overview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_organization_cash_overview(uuid) TO authenticated, service_role;
