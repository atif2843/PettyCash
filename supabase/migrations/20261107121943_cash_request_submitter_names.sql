CREATE OR REPLACE FUNCTION public.get_cash_request_submitter_names(
  p_organization_id uuid,
  p_request_ids uuid[] DEFAULT NULL
)
RETURNS TABLE(request_id uuid, requester_name text)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
  v_is_admin boolean;
  v_is_approver boolean;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;

  IF NOT private.is_active_organization_member(p_organization_id) THEN
    RAISE EXCEPTION 'An active organization membership is required.';
  END IF;

  v_is_admin := private.has_organization_role(
    p_organization_id,
    'admin'::public.organization_member_role
  );
  v_is_approver := private.has_organization_role(
    p_organization_id,
    'approver'::public.organization_member_role
  );

  IF NOT (v_is_admin OR v_is_approver) THEN
    RAISE EXCEPTION 'Only organization administrators and approvers can view request submitter names.';
  END IF;

  RETURN QUERY
  SELECT r.id, COALESCE(profile.full_name, 'Employee')::text
  FROM public.petty_cash_requests AS r
  LEFT JOIN public.profiles AS profile ON profile.id = r.requester_id
  WHERE r.organization_id = p_organization_id
    AND (
      p_request_ids IS NULL
      OR r.id = ANY(p_request_ids)
    )
    AND (
      v_is_admin
      OR (
        v_is_approver
        AND r.status = ANY (ARRAY[
          'submitted'::public.cash_request_status,
          'pending_approval'::public.cash_request_status,
          'approved'::public.cash_request_status,
          'rejected'::public.cash_request_status,
          'returned_for_correction'::public.cash_request_status,
          'partially_disbursed'::public.cash_request_status,
          'disbursed'::public.cash_request_status,
          'reconciliation_pending'::public.cash_request_status,
          'closed'::public.cash_request_status,
          'disputed'::public.cash_request_status
        ])
      )
    );
END;
$function$;

REVOKE ALL ON FUNCTION public.get_cash_request_submitter_names(uuid, uuid[])
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_cash_request_submitter_names(uuid, uuid[])
TO authenticated;
