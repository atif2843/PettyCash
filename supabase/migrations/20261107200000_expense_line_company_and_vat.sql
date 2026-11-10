ALTER TABLE public.expense_lines
  ADD COLUMN IF NOT EXISTS parent_company text,
  ADD COLUMN IF NOT EXISTS vat_amount_minor bigint NOT NULL DEFAULT 0;

ALTER TABLE public.expense_lines
  ADD CONSTRAINT expense_lines_parent_company_check
    CHECK (parent_company IS NULL OR parent_company IN ('NVSS', 'Turbo')) NOT VALID,
  ADD CONSTRAINT expense_lines_vat_amount_minor_check
    CHECK (vat_amount_minor >= 0 AND vat_amount_minor <= amount_minor) NOT VALID,
  ADD CONSTRAINT expense_lines_vat_category_check
    CHECK (category = 'VAT Utilities' OR vat_amount_minor = 0) NOT VALID;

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
  v_category text;
  v_parent_company text;
  v_amount_text text;
  v_vat_text text;
  v_vat_amount numeric;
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

    v_category := btrim(v_line->>'category');
    IF v_category NOT IN ('Utilities', 'VAT Utilities')
       AND (
         p_report_id IS NULL
         OR NOT EXISTS (
           SELECT 1
           FROM public.expense_lines el
           WHERE el.expense_report_id = p_report_id
             AND btrim(el.category) = v_category
         )
       ) THEN
      RAISE EXCEPTION 'Expense category must be Utilities or VAT Utilities.';
    END IF;

    v_parent_company := nullif(btrim(v_line->>'parent_company'), '');
    IF v_parent_company IS NULL
       OR v_parent_company NOT IN ('NVSS', 'Turbo') THEN
      RAISE EXCEPTION 'Each expense line requires parent company NVSS or Turbo.';
    END IF;

    v_amount_text := v_line->>'amount_minor';
    IF v_amount_text IS NULL
       OR v_amount_text !~ '^[0-9]+$'
       OR v_amount_text::numeric <= 0
       OR v_amount_text::numeric > 9223372036854775807 THEN
      RAISE EXCEPTION 'Each expense line requires a valid positive amount in minor currency units.';
    END IF;

    v_vat_text := coalesce(v_line->>'vat_amount_minor', '0');
    IF v_vat_text !~ '^[0-9]+$' THEN
      RAISE EXCEPTION 'VAT amount must be a non-negative amount in minor currency units.';
    END IF;
    v_vat_amount := v_vat_text::numeric;
    IF v_vat_amount > v_amount_text::numeric THEN
      RAISE EXCEPTION 'VAT amount cannot exceed the expense amount.';
    END IF;
    IF v_category <> 'VAT Utilities' AND v_vat_amount <> 0 THEN
      RAISE EXCEPTION 'VAT amount can only be recorded for VAT Utilities.';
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
      organization_id, expense_report_id, category, parent_company,
      description, amount_minor, vat_amount_minor, expense_date, merchant
    )
    VALUES (
      v_allocation.organization_id,
      v_report_id,
      btrim(v_line->>'category'),
      btrim(v_line->>'parent_company'),
      btrim(v_line->>'description'),
      (v_line->>'amount_minor')::bigint,
      coalesce((v_line->>'vat_amount_minor')::bigint, 0),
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

REVOKE ALL ON FUNCTION public.save_expense_report(uuid, jsonb, uuid, boolean)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_expense_report(uuid, jsonb, uuid, boolean)
  TO authenticated, service_role;
