DROP INDEX IF EXISTS public.expense_reports_one_per_allocation_unique;

CREATE OR REPLACE FUNCTION public.save_expense_report(
  p_allocation_id uuid,
  p_lines jsonb,
  p_report_id uuid,
  p_submit boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_allocation public.cash_allocations%rowtype;
  v_report public.expense_reports%rowtype;
  v_report_id uuid;
  v_total numeric := 0;
  v_other_reported bigint;
  v_disbursed bigint;
  v_returned bigint;
  v_line jsonb;
  v_amount_text text;
  v_expense_date date;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;
  IF p_allocation_id IS NULL THEN
    RAISE EXCEPTION 'A cash allocation is required.';
  END IF;
  IF p_lines IS NULL OR jsonb_typeof(p_lines) <> 'array' THEN
    RAISE EXCEPTION 'Expense lines must be a JSON array.';
  END IF;

  SELECT a.* INTO v_allocation
  FROM public.cash_allocations a
  WHERE a.id = p_allocation_id
  FOR UPDATE;

  IF NOT FOUND
     OR NOT private.is_active_organization_member(v_allocation.organization_id)
     OR v_allocation.employee_id <> v_user_id THEN
    RAISE EXCEPTION 'Cash allocation does not exist or is not accessible.';
  END IF;
  IF v_allocation.status <> 'active' THEN
    RAISE EXCEPTION 'Only active cash allocations can receive expense reports.';
  END IF;

  SELECT coalesce(sum(d.amount_minor), 0)
  INTO v_disbursed
  FROM public.cash_disbursements d
  WHERE d.allocation_id = v_allocation.id;

  IF v_disbursed <= 0 THEN
    RAISE EXCEPTION 'Cash must be disbursed before expenses can be submitted.';
  END IF;

  IF p_report_id IS NOT NULL THEN
    SELECT er.* INTO v_report
    FROM public.expense_reports er
    WHERE er.id = p_report_id
      AND er.allocation_id = v_allocation.id
    FOR UPDATE;

    IF NOT FOUND
       OR v_report.submitted_by <> v_user_id
       OR v_report.status NOT IN ('draft', 'returned_for_correction') THEN
      RAISE EXCEPTION 'Only your draft or returned expense report can be edited.';
    END IF;
    IF EXISTS (
      SELECT 1
      FROM public.expense_lines el
      JOIN public.attachments at
        ON at.organization_id = el.organization_id
       AND at.expense_line_id = el.id
      WHERE el.expense_report_id = v_report.id
    ) THEN
      RAISE EXCEPTION 'Remove existing receipt attachments before replacing expense lines.';
    END IF;
  END IF;

  IF jsonb_array_length(p_lines) = 0 AND p_submit THEN
    RAISE EXCEPTION 'A submitted expense report must contain at least one line.';
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines)
  LOOP
    IF jsonb_typeof(v_line) <> 'object'
       OR nullif(btrim(v_line->>'category'), '') IS NULL
       OR nullif(btrim(v_line->>'description'), '') IS NULL THEN
      RAISE EXCEPTION 'Each expense line requires category, description, positive amount, and date.';
    END IF;

    v_amount_text := v_line->>'amount_minor';
    IF v_amount_text IS NULL
       OR v_amount_text !~ '^[0-9]+$'
       OR v_amount_text::numeric <= 0
       OR v_amount_text::numeric > 9223372036854775807 THEN
      RAISE EXCEPTION 'Each expense line requires a valid positive amount in minor currency units.';
    END IF;

    IF coalesce(v_line->>'expense_date', '') !~ '^\d{4}-\d{2}-\d{2}$' THEN
      RAISE EXCEPTION 'Each expense line requires a valid expense date.';
    END IF;
    v_expense_date := (v_line->>'expense_date')::date;
    v_total := v_total + v_amount_text::numeric;
  END LOOP;

  IF v_total > 9223372036854775807 THEN
    RAISE EXCEPTION 'Expense total exceeds the supported amount.';
  END IF;

  SELECT coalesce(sum(er.total_minor), 0)
  INTO v_other_reported
  FROM public.expense_reports er
  WHERE er.allocation_id = v_allocation.id
    AND (p_report_id IS NULL OR er.id <> p_report_id);

  SELECT coalesce(sum(cr.amount_minor), 0)
  INTO v_returned
  FROM public.cash_returns cr
  WHERE cr.allocation_id = v_allocation.id;

  IF v_total + v_other_reported + v_returned > v_disbursed THEN
    RAISE EXCEPTION 'Reported expenses and returns exceed the total cash disbursed for this allocation.';
  END IF;

  IF p_report_id IS NULL THEN
    INSERT INTO public.expense_reports (
      organization_id, allocation_id, disbursement_id, submitted_by
    )
    VALUES (
      v_allocation.organization_id, v_allocation.id, NULL, v_user_id
    )
    RETURNING * INTO v_report;
    v_report_id := v_report.id;
  ELSE
    v_report_id := v_report.id;
    DELETE FROM public.expense_lines
    WHERE expense_report_id = v_report_id;
  END IF;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines)
  LOOP
    INSERT INTO public.expense_lines (
      organization_id, expense_report_id, category, description,
      amount_minor, expense_date, merchant
    )
    VALUES (
      v_allocation.organization_id,
      v_report_id,
      btrim(v_line->>'category'),
      btrim(v_line->>'description'),
      (v_line->>'amount_minor')::bigint,
      (v_line->>'expense_date')::date,
      nullif(btrim(v_line->>'merchant'), '')
    );
  END LOOP;

  UPDATE public.expense_reports
  SET total_minor = v_total::bigint,
      status = CASE
        WHEN p_submit THEN 'submitted'::public.expense_report_status
        ELSE 'draft'::public.expense_report_status
      END,
      submitted_at = CASE WHEN p_submit THEN now() ELSE NULL END,
      reviewed_by = NULL,
      reviewed_at = NULL,
      review_comments = NULL
  WHERE id = v_report_id;

  INSERT INTO public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  )
  VALUES (
    v_allocation.organization_id,
    v_user_id,
    CASE WHEN p_submit THEN 'expense_report_submitted' ELSE 'expense_report_saved' END,
    'expense_report',
    v_report_id,
    jsonb_build_object(
      'allocation_id', v_allocation.id,
      'total_minor', v_total,
      'line_count', jsonb_array_length(p_lines),
      'currency_code', (
        SELECT o.currency_code
        FROM public.organizations o
        WHERE o.id = v_allocation.organization_id
      )
    )
  );

  RETURN v_report_id;
EXCEPTION
  WHEN invalid_text_representation OR numeric_value_out_of_range
    OR datetime_field_overflow OR invalid_datetime_format THEN
    RAISE EXCEPTION 'Expense line contains an invalid amount or date.';
END;
$function$;

CREATE OR REPLACE FUNCTION public.save_expense_report(
  p_allocation_id uuid,
  p_lines jsonb,
  p_submit boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  RETURN public.save_expense_report(
    p_allocation_id,
    p_lines,
    NULL::uuid,
    p_submit
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_expense_allocation_summaries(
  p_organization_id uuid,
  p_employee_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_allocations jsonb;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;
  IF NOT private.is_active_organization_member(p_organization_id) THEN
    RAISE EXCEPTION 'Active organization membership required.';
  END IF;
  IF (p_employee_id IS NULL OR p_employee_id <> v_user_id)
     AND NOT (
       private.has_organization_role(p_organization_id, 'admin'::public.organization_member_role)
       OR private.has_organization_role(p_organization_id, 'approver'::public.organization_member_role)
     ) THEN
    RAISE EXCEPTION 'Only organization administrators and approvers can view all allocation summaries.';
  END IF;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'allocation_id', a.id,
      'request_id', r.id,
      'request_number', r.request_number,
      'purpose', r.purpose,
      'allocation_name', coalesce(
        nullif(concat_ws(' - ', nullif(btrim(r.request_number::text), ''), nullif(btrim(r.purpose), '')), ''),
        'Cash allocation'
      ),
      'status', a.status,
      'disbursed_minor', balance.disbursed_minor,
      'reported_expenses_minor', balance.reported_minor,
      'returned_minor', balance.returned_minor,
      'remaining_minor', greatest(
        balance.disbursed_minor - balance.reported_minor - balance.returned_minor,
        0
      )
    )
    ORDER BY a.created_at DESC
  ), '[]'::jsonb)
  INTO v_allocations
  FROM public.cash_allocations a
  JOIN public.petty_cash_requests r ON r.id = a.request_id
  CROSS JOIN LATERAL (
    SELECT
      coalesce((
        SELECT sum(d.amount_minor)
        FROM public.cash_disbursements d
        WHERE d.allocation_id = a.id
      ), 0)::bigint AS disbursed_minor,
      coalesce((
        SELECT sum(er.total_minor)
        FROM public.expense_reports er
        WHERE er.allocation_id = a.id
      ), 0)::bigint AS reported_minor,
      coalesce((
        SELECT sum(cr.amount_minor)
        FROM public.cash_returns cr
        WHERE cr.allocation_id = a.id
      ), 0)::bigint AS returned_minor
  ) balance
  WHERE a.organization_id = p_organization_id
    AND (p_employee_id IS NULL OR a.employee_id = p_employee_id);

  RETURN jsonb_build_object('allocations', v_allocations);
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_employee_cash_wallet(
  p_organization_id uuid,
  p_employee_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_employee_id uuid := coalesce(p_employee_id, auth.uid());
  v_currency text;
  v_allocations jsonb;
  v_totals jsonb;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  IF NOT private.is_active_organization_member(p_organization_id) THEN
    RAISE EXCEPTION 'Active organization membership required';
  END IF;
  IF v_employee_id <> v_user_id AND NOT (
    private.has_organization_role(p_organization_id, 'admin'::public.organization_member_role)
    OR private.has_organization_role(p_organization_id, 'approver'::public.organization_member_role)
  ) THEN
    RAISE EXCEPTION 'You can only view your own wallet';
  END IF;

  SELECT currency_code INTO v_currency
  FROM public.organizations
  WHERE id = p_organization_id;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'allocation_id', a.id,
      'request_id', r.id,
      'request_number', r.request_number,
      'purpose', r.purpose,
      'allocation_name', coalesce(
        nullif(concat_ws(' - ', nullif(btrim(r.request_number::text), ''), nullif(btrim(r.purpose), '')), ''),
        'Cash allocation'
      ),
      'status', r.status,
      'approved_minor', a.approved_amount_minor,
      'disbursed_minor', balance.disbursed_minor,
      'reported_expenses_minor', balance.reported_minor,
      'returned_minor', balance.returned_minor,
      'remaining_minor', greatest(
        balance.disbursed_minor - balance.reported_minor - balance.returned_minor,
        0
      ),
      'not_yet_issued_minor', greatest(
        a.approved_amount_minor - balance.disbursed_minor - a.released_amount_minor,
        0
      ),
      'currency_code', v_currency
    )
    ORDER BY a.created_at DESC
  ), '[]'::jsonb)
  INTO v_allocations
  FROM public.cash_allocations a
  JOIN public.petty_cash_requests r ON r.id = a.request_id
  CROSS JOIN LATERAL (
    SELECT
      coalesce((
        SELECT sum(d.amount_minor)
        FROM public.cash_disbursements d
        WHERE d.allocation_id = a.id
      ), 0)::bigint AS disbursed_minor,
      coalesce((
        SELECT sum(er.total_minor)
        FROM public.expense_reports er
        WHERE er.allocation_id = a.id
      ), 0)::bigint AS reported_minor,
      coalesce((
        SELECT sum(cr.amount_minor)
        FROM public.cash_returns cr
        WHERE cr.allocation_id = a.id
      ), 0)::bigint AS returned_minor
  ) balance
  WHERE a.organization_id = p_organization_id
    AND a.employee_id = v_employee_id;

  SELECT jsonb_build_object(
    'currently_held_minor', coalesce((
      SELECT sum(CASE WHEN t.direction = 'in' THEN t.amount_minor ELSE -t.amount_minor END)
      FROM public.cash_transactions t
      JOIN public.cash_accounts ca ON ca.id = t.cash_account_id
      WHERE ca.organization_id = p_organization_id
        AND ca.custodian_id = v_employee_id
    ), 0),
    'disbursed_minor', coalesce((
      SELECT sum(cd.amount_minor)
      FROM public.cash_disbursements cd
      JOIN public.cash_allocations a ON a.id = cd.allocation_id
      WHERE a.organization_id = p_organization_id
        AND a.employee_id = v_employee_id
    ), 0),
    'reported_expenses_minor', coalesce((
      SELECT sum(er.total_minor)
      FROM public.expense_reports er
      WHERE er.organization_id = p_organization_id
        AND er.submitted_by = v_employee_id
    ), 0),
    'not_yet_issued_minor', coalesce((
      SELECT sum(greatest(
        a.approved_amount_minor
        - coalesce((
          SELECT sum(d.amount_minor)
          FROM public.cash_disbursements d
          WHERE d.allocation_id = a.id
        ), 0)
        - a.released_amount_minor,
        0
      ))
      FROM public.cash_allocations a
      WHERE a.organization_id = p_organization_id
        AND a.employee_id = v_employee_id
    ), 0),
    'currency_code', v_currency
  ) INTO v_totals;

  RETURN jsonb_build_object(
    'allocations', v_allocations,
    'currency_code', v_currency,
    'totals', v_totals
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_cash_request_reconciliation(p_request_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_request public.petty_cash_requests%rowtype;
  v_allocation public.cash_allocations%rowtype;
  v_currency text;
  v_disbursed bigint;
  v_returned bigint;
  v_reported bigint;
  v_approved_expenses bigint;
  v_pending_expenses bigint;
  v_report_count bigint;
  v_all_approved boolean;
  v_status text;
  v_held bigint;
  v_unaccounted bigint;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required';
  END IF;
  SELECT * INTO v_request
  FROM public.petty_cash_requests
  WHERE id = p_request_id;

  IF NOT FOUND
     OR NOT private.is_active_organization_member(v_request.organization_id)
     OR NOT (
       v_request.requester_id = v_user_id
       OR private.has_organization_role(v_request.organization_id, 'admin'::public.organization_member_role)
       OR private.has_organization_role(v_request.organization_id, 'approver'::public.organization_member_role)
       OR private.has_organization_role(v_request.organization_id, 'cashier'::public.organization_member_role)
     ) THEN
    RAISE EXCEPTION 'Request does not exist or is not accessible';
  END IF;

  SELECT currency_code INTO v_currency
  FROM public.organizations
  WHERE id = v_request.organization_id;
  SELECT * INTO v_allocation
  FROM public.cash_allocations
  WHERE request_id = v_request.id;

  IF v_allocation.id IS NULL THEN
    RETURN jsonb_build_object(
      'request_id', v_request.id,
      'currency_code', v_currency,
      'approved_minor', v_request.amount_minor,
      'disbursed_minor', 0,
      'not_yet_issued_minor', v_request.amount_minor,
      'reported_expenses_minor', 0,
      'approved_expenses_minor', 0,
      'pending_expenses_minor', 0,
      'returned_minor', 0,
      'currently_held_minor', 0,
      'unaccounted_minor', 0,
      'balanced', false,
      'expense_report_status', NULL
    );
  END IF;

  SELECT coalesce(sum(d.amount_minor), 0)
  INTO v_disbursed
  FROM public.cash_disbursements d
  WHERE d.allocation_id = v_allocation.id;
  SELECT coalesce(sum(cr.amount_minor), 0)
  INTO v_returned
  FROM public.cash_returns cr
  WHERE cr.allocation_id = v_allocation.id;
  SELECT
    count(*),
    coalesce(sum(er.total_minor), 0),
    coalesce(sum(er.total_minor) FILTER (WHERE er.status = 'approved'), 0),
    coalesce(sum(er.total_minor) FILTER (
      WHERE er.status IN ('submitted', 'returned_for_correction')
    ), 0),
    coalesce(bool_and(er.status = 'approved'), false),
    min(er.status::text)
  INTO
    v_report_count,
    v_reported,
    v_approved_expenses,
    v_pending_expenses,
    v_all_approved,
    v_status
  FROM public.expense_reports er
  WHERE er.allocation_id = v_allocation.id;

  v_held := greatest(v_disbursed - v_reported - v_returned, 0);
  v_unaccounted := v_disbursed - v_approved_expenses - v_returned;

  RETURN jsonb_build_object(
    'request_id', v_request.id,
    'request_number', v_request.request_number,
    'allocation_id', v_allocation.id,
    'allocation_status', v_allocation.status,
    'currency_code', v_currency,
    'approved_minor', v_allocation.approved_amount_minor,
    'disbursed_minor', v_disbursed,
    'released_minor', v_allocation.released_amount_minor,
    'not_yet_issued_minor', greatest(
      v_allocation.approved_amount_minor - v_disbursed - v_allocation.released_amount_minor,
      0
    ),
    'reported_expenses_minor', v_reported,
    'approved_expenses_minor', v_approved_expenses,
    'pending_expenses_minor', v_pending_expenses,
    'returned_minor', v_returned,
    'currently_held_minor', v_held,
    'overreported_minor', greatest(v_reported - v_disbursed - v_returned, 0),
    'unaccounted_minor', v_unaccounted,
    'expense_report_status', CASE
      WHEN v_report_count = 0 THEN NULL
      WHEN v_report_count = 1 THEN v_status
      ELSE 'multiple'
    END,
    'balanced', (
      v_report_count > 0
      AND v_all_approved
      AND v_held = 0
      AND v_unaccounted = 0
      AND v_disbursed + v_allocation.released_amount_minor = v_allocation.approved_amount_minor
    )
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_cash_allocation_details(p_allocation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_allocation public.cash_allocations%rowtype;
  v_request public.petty_cash_requests%rowtype;
  v_currency text;
  v_disbursed bigint;
  v_reported bigint;
  v_approved_expenses bigint;
  v_returned bigint;
  v_reports jsonb;
  v_disbursements jsonb;
  v_returns jsonb;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO v_allocation
  FROM public.cash_allocations
  WHERE id = p_allocation_id;

  IF NOT FOUND
     OR NOT private.is_active_organization_member(v_allocation.organization_id)
     OR NOT (
       v_allocation.employee_id = v_user_id
       OR private.has_organization_role(v_allocation.organization_id, 'admin'::public.organization_member_role)
       OR private.has_organization_role(v_allocation.organization_id, 'approver'::public.organization_member_role)
       OR private.has_organization_role(v_allocation.organization_id, 'cashier'::public.organization_member_role)
     ) THEN
    RAISE EXCEPTION 'Allocation does not exist or is not accessible';
  END IF;

  SELECT * INTO v_request
  FROM public.petty_cash_requests
  WHERE id = v_allocation.request_id;
  SELECT currency_code INTO v_currency
  FROM public.organizations
  WHERE id = v_allocation.organization_id;
  SELECT coalesce(sum(d.amount_minor), 0)
  INTO v_disbursed
  FROM public.cash_disbursements d
  WHERE d.allocation_id = v_allocation.id;
  SELECT
    coalesce(sum(er.total_minor), 0),
    coalesce(sum(er.total_minor) FILTER (WHERE er.status = 'approved'), 0)
  INTO v_reported, v_approved_expenses
  FROM public.expense_reports er
  WHERE er.allocation_id = v_allocation.id;
  SELECT coalesce(sum(cr.amount_minor), 0)
  INTO v_returned
  FROM public.cash_returns cr
  WHERE cr.allocation_id = v_allocation.id;

  SELECT coalesce(jsonb_agg(
    jsonb_build_object(
      'id', er.id,
      'status', er.status,
      'total_minor', er.total_minor,
      'returned_cash_minor', er.returned_cash_minor,
      'submitted_at', er.submitted_at,
      'reviewed_at', er.reviewed_at,
      'reviewed_by', er.reviewed_by,
      'review_comments', er.review_comments,
      'lines', coalesce((
        SELECT jsonb_agg(jsonb_build_object(
          'id', el.id,
          'category', el.category,
          'description', el.description,
          'amount_minor', el.amount_minor,
          'expense_date', el.expense_date,
          'merchant', el.merchant
        ) ORDER BY el.expense_date, el.created_at)
        FROM public.expense_lines el
        WHERE el.expense_report_id = er.id
      ), '[]'::jsonb)
    )
    ORDER BY er.created_at
  ), '[]'::jsonb)
  INTO v_reports
  FROM public.expense_reports er
  WHERE er.allocation_id = v_allocation.id;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', d.id,
    'amount_minor', d.amount_minor,
    'currency_code', d.currency_code,
    'paid_at', d.paid_at,
    'paid_by', d.paid_by,
    'received_by', d.received_by,
    'cash_account_id', d.cash_account_id,
    'reference', d.reference,
    'acknowledged_at', d.acknowledged_at,
    'acknowledgement_method', d.acknowledgement_method
  ) ORDER BY d.paid_at), '[]'::jsonb)
  INTO v_disbursements
  FROM public.cash_disbursements d
  WHERE d.allocation_id = v_allocation.id;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', cr.id,
    'amount_minor', cr.amount_minor,
    'reference', cr.reference,
    'received_at', cr.received_at,
    'cash_account_id', cr.cash_account_id,
    'received_from', cr.received_from,
    'recorded_by', cr.recorded_by,
    'expense_report_id', cr.expense_report_id
  ) ORDER BY cr.received_at), '[]'::jsonb)
  INTO v_returns
  FROM public.cash_returns cr
  WHERE cr.allocation_id = v_allocation.id;

  RETURN jsonb_build_object(
    'allocation', jsonb_build_object(
      'id', v_allocation.id,
      'status', v_allocation.status,
      'approved_minor', v_allocation.approved_amount_minor,
      'released_minor', v_allocation.released_amount_minor,
      'release_reason', v_allocation.release_reason,
      'created_at', v_allocation.created_at,
      'closed_at', v_allocation.closed_at
    ),
    'request', jsonb_build_object(
      'id', v_request.id,
      'request_number', v_request.request_number,
      'purpose', v_request.purpose,
      'category', v_request.category,
      'status', v_request.status,
      'needed_by', v_request.needed_by
    ),
    'currency_code', v_currency,
    'totals', jsonb_build_object(
      'disbursed_minor', v_disbursed,
      'not_yet_issued_minor', greatest(
        v_allocation.approved_amount_minor - v_disbursed - v_allocation.released_amount_minor,
        0
      ),
      'expenses_minor', v_reported,
      'approved_expenses_minor', v_approved_expenses,
      'returned_minor', v_returned,
      'currently_held_minor', greatest(v_disbursed - v_reported - v_returned, 0),
      'overreported_minor', greatest(v_reported - v_disbursed - v_returned, 0)
    ),
    'disbursements', v_disbursements,
    'expense_report', CASE
      WHEN jsonb_array_length(v_reports) = 1 THEN v_reports->0
      ELSE NULL
    END,
    'expense_reports', v_reports,
    'cash_returns', v_returns
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.close_cash_allocation(p_allocation_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_allocation public.cash_allocations%rowtype;
  v_request public.petty_cash_requests%rowtype;
  v_disbursed bigint;
  v_report_count bigint;
  v_expenses bigint;
  v_all_approved boolean;
  v_returned bigint;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;
  SELECT * INTO v_allocation
  FROM public.cash_allocations
  WHERE id = p_allocation_id
  FOR UPDATE;

  IF NOT FOUND
     OR NOT private.is_active_organization_member(v_allocation.organization_id)
     OR NOT (
       private.has_organization_role(v_allocation.organization_id, 'admin'::public.organization_member_role)
       OR private.has_organization_role(v_allocation.organization_id, 'cashier'::public.organization_member_role)
     ) THEN
    RAISE EXCEPTION 'Admin or cashier access required';
  END IF;
  IF v_allocation.status NOT IN ('active', 'reconciliation_pending') THEN
    RAISE EXCEPTION 'Open allocation not found';
  END IF;

  SELECT * INTO v_request
  FROM public.petty_cash_requests
  WHERE id = v_allocation.request_id
  FOR UPDATE;
  SELECT coalesce(sum(d.amount_minor), 0)
  INTO v_disbursed
  FROM public.cash_disbursements d
  WHERE d.allocation_id = v_allocation.id;
  IF v_disbursed + v_allocation.released_amount_minor <> v_allocation.approved_amount_minor THEN
    RAISE EXCEPTION 'Allocation must be fully disbursed or have its remainder explicitly released';
  END IF;

  SELECT
    count(*),
    coalesce(sum(er.total_minor), 0),
    coalesce(bool_and(er.status = 'approved'), false)
  INTO v_report_count, v_expenses, v_all_approved
  FROM public.expense_reports er
  WHERE er.allocation_id = v_allocation.id;
  IF v_report_count = 0 THEN
    RAISE EXCEPTION 'At least one approved expense report is required';
  END IF;
  IF NOT v_all_approved THEN
    RAISE EXCEPTION 'Every expense report for this allocation must be approved before closing';
  END IF;

  SELECT coalesce(sum(cr.amount_minor), 0)
  INTO v_returned
  FROM public.cash_returns cr
  WHERE cr.allocation_id = v_allocation.id;
  IF v_disbursed - v_expenses - v_returned <> 0 THEN
    RAISE EXCEPTION 'Allocation has an unreconciled balance';
  END IF;

  UPDATE public.cash_allocations
  SET status = 'closed', closed_at = now()
  WHERE id = v_allocation.id;
  UPDATE public.petty_cash_requests
  SET status = 'closed'
  WHERE id = v_request.id;

  INSERT INTO public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  )
  VALUES (
    v_request.organization_id,
    v_user_id,
    'cash_allocation_closed',
    'cash_allocation',
    v_allocation.id,
    jsonb_build_object(
      'request_id', v_request.id,
      'disbursed_minor', v_disbursed,
      'approved_expenses_minor', v_expenses,
      'returned_minor', v_returned,
      'released_minor', v_allocation.released_amount_minor,
      'currency_code', v_request.currency_code
    )
  );
  RETURN true;
END;
$function$;

CREATE OR REPLACE FUNCTION public.record_cash_return_for_report(
  p_allocation_id uuid,
  p_report_id uuid,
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
DECLARE
  v_user_id uuid := auth.uid();
  v_allocation public.cash_allocations%rowtype;
  v_account public.cash_accounts%rowtype;
  v_report public.expense_reports%rowtype;
  v_existing public.cash_returns%rowtype;
  v_disbursed bigint;
  v_reported bigint;
  v_returned bigint;
  v_return_id uuid;
  v_transaction_id uuid;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;
  IF p_amount_minor IS NULL OR p_amount_minor <= 0 THEN
    RAISE EXCEPTION 'Return amount must be positive.';
  END IF;
  IF p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'An idempotency key is required.';
  END IF;
  IF p_reference IS NULL OR length(btrim(p_reference)) = 0 OR length(btrim(p_reference)) > 200 THEN
    RAISE EXCEPTION 'A valid return reference is required.';
  END IF;

  SELECT a.* INTO v_allocation
  FROM public.cash_allocations a
  WHERE a.id = p_allocation_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cash allocation does not exist.';
  END IF;
  IF NOT private.is_active_organization_member(v_allocation.organization_id)
     OR NOT (
       private.has_organization_role(v_allocation.organization_id, 'admin'::public.organization_member_role)
       OR private.has_organization_role(v_allocation.organization_id, 'cashier'::public.organization_member_role)
     ) THEN
    RAISE EXCEPTION 'Only an active organization administrator or cashier can record cash returns.';
  END IF;
  IF v_allocation.status <> 'active' THEN
    RAISE EXCEPTION 'Cash allocation is not active.';
  END IF;

  SELECT ca.* INTO v_account
  FROM public.cash_accounts ca
  WHERE ca.id = p_cash_account_id
    AND ca.organization_id = v_allocation.organization_id
  FOR UPDATE;
  IF NOT FOUND OR NOT v_account.is_active THEN
    RAISE EXCEPTION 'Active cash account does not exist in this organization.';
  END IF;

  SELECT cr.* INTO v_existing
  FROM public.cash_returns cr
  WHERE cr.organization_id = v_allocation.organization_id
    AND cr.idempotency_key = p_idempotency_key;
  IF FOUND THEN
    IF v_existing.allocation_id <> p_allocation_id
       OR v_existing.expense_report_id <> p_report_id
       OR v_existing.cash_account_id <> p_cash_account_id
       OR v_existing.amount_minor <> p_amount_minor
       OR v_existing.reference <> btrim(p_reference) THEN
      RAISE EXCEPTION 'Idempotency key is already used for a different cash return.';
    END IF;
    RETURN v_existing.id;
  END IF;

  SELECT er.* INTO v_report
  FROM public.expense_reports er
  WHERE er.id = p_report_id
    AND er.allocation_id = v_allocation.id
  FOR UPDATE;
  IF NOT FOUND OR v_report.status <> 'approved' THEN
    RAISE EXCEPTION 'Select an approved expense report for this cash return.';
  END IF;

  SELECT coalesce(sum(d.amount_minor), 0)
  INTO v_disbursed
  FROM public.cash_disbursements d
  WHERE d.allocation_id = v_allocation.id;
  SELECT coalesce(sum(er.total_minor), 0)
  INTO v_reported
  FROM public.expense_reports er
  WHERE er.allocation_id = v_allocation.id;
  SELECT coalesce(sum(cr.amount_minor), 0)
  INTO v_returned
  FROM public.cash_returns cr
  WHERE cr.allocation_id = v_allocation.id;
  IF p_amount_minor > v_disbursed - v_reported - v_returned THEN
    RAISE EXCEPTION 'Cash return exceeds the remaining allocation-wide unreconciled amount.';
  END IF;

  INSERT INTO public.cash_returns (
    organization_id, allocation_id, expense_report_id, cash_account_id,
    received_from, recorded_by, amount_minor, currency_code, reference,
    idempotency_key
  )
  VALUES (
    v_allocation.organization_id, v_allocation.id, v_report.id, v_account.id,
    v_allocation.employee_id, v_user_id, p_amount_minor, v_account.currency_code,
    btrim(p_reference), p_idempotency_key
  )
  RETURNING id INTO v_return_id;

  INSERT INTO public.cash_transactions (
    organization_id, cash_account_id, transaction_type, amount_minor, direction,
    request_id, expense_report_id, created_by, reference, description
  )
  VALUES (
    v_allocation.organization_id, v_account.id, 'cash_return', p_amount_minor, 'in',
    v_allocation.request_id, v_report.id, v_user_id, btrim(p_reference),
    'Cash returned against an approved expense report.'
  )
  RETURNING id INTO v_transaction_id;

  UPDATE public.expense_reports
  SET returned_cash_minor = coalesce((
    SELECT sum(cr.amount_minor)
    FROM public.cash_returns cr
    WHERE cr.expense_report_id = v_report.id
  ), 0)
  WHERE id = v_report.id;

  INSERT INTO public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  )
  VALUES (
    v_allocation.organization_id,
    v_user_id,
    'cash_return_recorded',
    'cash_return',
    v_return_id,
    jsonb_build_object(
      'allocation_id', v_allocation.id,
      'expense_report_id', v_report.id,
      'cash_transaction_id', v_transaction_id,
      'amount_minor', p_amount_minor,
      'currency_code', v_account.currency_code,
      'reference', btrim(p_reference)
    )
  );
  RETURN v_return_id;
END;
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
DECLARE
  v_user_id uuid := auth.uid();
  v_allocation public.cash_allocations%rowtype;
  v_existing public.cash_returns%rowtype;
  v_report_count bigint;
  v_report_id uuid;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;
  IF p_amount_minor IS NULL OR p_amount_minor <= 0 THEN
    RAISE EXCEPTION 'Return amount must be positive.';
  END IF;
  IF p_idempotency_key IS NULL THEN
    RAISE EXCEPTION 'An idempotency key is required.';
  END IF;
  IF p_reference IS NULL OR length(btrim(p_reference)) = 0 OR length(btrim(p_reference)) > 200 THEN
    RAISE EXCEPTION 'A valid return reference is required.';
  END IF;
  SELECT a.* INTO v_allocation
  FROM public.cash_allocations a
  WHERE a.id = p_allocation_id;
  IF NOT FOUND
     OR NOT private.is_active_organization_member(v_allocation.organization_id)
     OR NOT (
       private.has_organization_role(v_allocation.organization_id, 'admin'::public.organization_member_role)
       OR private.has_organization_role(v_allocation.organization_id, 'cashier'::public.organization_member_role)
     ) THEN
    RAISE EXCEPTION 'Only an active organization administrator or cashier can record cash returns.';
  END IF;
  IF v_allocation.status <> 'active' THEN
    RAISE EXCEPTION 'Cash allocation is not active.';
  END IF;

  SELECT cr.* INTO v_existing
  FROM public.cash_returns cr
  WHERE cr.organization_id = v_allocation.organization_id
    AND cr.idempotency_key = p_idempotency_key;
  IF FOUND THEN
    IF v_existing.allocation_id <> p_allocation_id
       OR v_existing.cash_account_id <> p_cash_account_id
       OR v_existing.amount_minor <> p_amount_minor
       OR v_existing.reference <> btrim(p_reference) THEN
      RAISE EXCEPTION 'Idempotency key is already used for a different cash return.';
    END IF;
    RETURN v_existing.id;
  END IF;

  SELECT count(*) INTO v_report_count
  FROM public.expense_reports er
  WHERE er.allocation_id = p_allocation_id
    AND er.status = 'approved';

  IF v_report_count <> 1 THEN
    RAISE EXCEPTION 'Select an approved expense report when recording a cash return.';
  END IF;

  SELECT er.id INTO v_report_id
  FROM public.expense_reports er
  WHERE er.allocation_id = p_allocation_id
    AND er.status = 'approved'
  ORDER BY er.created_at DESC
  LIMIT 1;

  RETURN public.record_cash_return_for_report(
    p_allocation_id,
    v_report_id,
    p_cash_account_id,
    p_amount_minor,
    p_reference,
    p_idempotency_key
  );
END;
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
BEGIN
  RAISE EXCEPTION 'This legacy cash return method is disabled. Use record_cash_return_for_report.';
END;
$function$;

REVOKE ALL ON FUNCTION public.get_expense_allocation_summaries(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.save_expense_report(uuid, jsonb, uuid, boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.record_cash_return_for_report(uuid, uuid, uuid, bigint, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_expense_allocation_summaries(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.save_expense_report(uuid, jsonb, uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.record_cash_return_for_report(uuid, uuid, uuid, bigint, text, uuid) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.record_cash_return(uuid, bigint, text) FROM PUBLIC, anon, authenticated;
