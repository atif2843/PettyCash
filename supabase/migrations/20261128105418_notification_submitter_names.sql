CREATE OR REPLACE FUNCTION public.notify_cash_request_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_status text := NEW.status::text;
  v_old_status text;
  v_reviewer record;
  v_label text := coalesce(nullif(btrim(NEW.request_number::text), ''), 'Cash request');
  v_submitter_name text := coalesce(
    (
      SELECT nullif(btrim(profile.full_name), '')
      FROM public.profiles profile
      WHERE profile.id = NEW.requester_id
    ),
    'An organization member'
  );
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_old_status := OLD.status::text;
    IF v_old_status = v_status THEN
      RETURN NEW;
    END IF;
  END IF;

  IF v_status IN ('submitted', 'pending_approval')
     AND coalesce(v_old_status, '') NOT IN ('submitted', 'pending_approval') THEN
    FOR v_reviewer IN
      SELECT DISTINCT om.user_id
      FROM public.organization_members om
      JOIN public.organization_member_roles omr
        ON omr.organization_id = om.organization_id
       AND omr.user_id = om.user_id
      WHERE om.organization_id = NEW.organization_id
        AND om.is_active
        AND omr.role::text IN ('admin', 'approver')
    LOOP
      PERFORM public.create_cashly_notification(
        NEW.organization_id,
        v_reviewer.user_id,
        'requests',
        'Cash request needs review',
        v_submitter_name || ' submitted a cash request for review.',
        'request',
        NEW.id
      );
    END LOOP;
  ELSIF v_status IN ('approved', 'rejected', 'returned_for_correction')
        AND coalesce(v_old_status, '') IS DISTINCT FROM v_status THEN
    PERFORM public.create_cashly_notification(
      NEW.organization_id,
      NEW.requester_id,
      'requests',
      CASE v_status
        WHEN 'approved' THEN 'Cash request approved'
        WHEN 'rejected' THEN 'Cash request rejected'
        ELSE 'Cash request returned for correction'
      END,
      v_label || ' status changed to ' || replace(v_status, '_', ' ') || '.',
      'request',
      NEW.id
    );
  END IF;

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.notify_expense_report_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_status text := NEW.status::text;
  v_old_status text;
  v_reviewer record;
  v_submitter_name text := coalesce(
    (
      SELECT nullif(btrim(profile.full_name), '')
      FROM public.profiles profile
      WHERE profile.id = NEW.submitted_by
    ),
    'An organization member'
  );
BEGIN
  IF TG_OP = 'UPDATE' THEN
    v_old_status := OLD.status::text;
    IF v_old_status = v_status THEN
      RETURN NEW;
    END IF;
  END IF;

  IF v_status = 'submitted' AND coalesce(v_old_status, '') <> 'submitted' THEN
    FOR v_reviewer IN
      SELECT DISTINCT om.user_id
      FROM public.organization_members om
      JOIN public.organization_member_roles omr
        ON omr.organization_id = om.organization_id
       AND omr.user_id = om.user_id
      WHERE om.organization_id = NEW.organization_id
        AND om.is_active
        AND omr.role::text IN ('admin', 'approver')
    LOOP
      PERFORM public.create_cashly_notification(
        NEW.organization_id,
        v_reviewer.user_id,
        'expenses',
        'Expense report needs review',
        v_submitter_name || ' submitted an expense report for review.',
        'expense_report',
        NEW.id
      );
    END LOOP;
  ELSIF v_status IN ('approved', 'rejected', 'returned_for_correction')
        AND coalesce(v_old_status, '') IS DISTINCT FROM v_status THEN
    PERFORM public.create_cashly_notification(
      NEW.organization_id,
      NEW.submitted_by,
      'expenses',
      CASE v_status
        WHEN 'approved' THEN 'Expense report approved'
        WHEN 'rejected' THEN 'Expense report rejected'
        ELSE 'Expense report returned for correction'
      END,
      'Your expense report status changed to ' || replace(v_status, '_', ' ') || '.',
      'expense_report',
      NEW.id
    );
  END IF;

  RETURN NEW;
END;
$function$;
