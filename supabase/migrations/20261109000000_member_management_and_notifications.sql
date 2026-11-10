CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  category text NOT NULL CHECK (category IN ('requests', 'expenses', 'cash')),
  title text NOT NULL,
  body text NOT NULL,
  entity_type text NOT NULL,
  entity_id uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz
);

CREATE INDEX IF NOT EXISTS notifications_user_unread_idx
  ON public.notifications (user_id, created_at DESC)
  WHERE read_at IS NULL;

CREATE INDEX IF NOT EXISTS notifications_org_user_created_idx
  ON public.notifications (organization_id, user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.notification_preferences (
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  push_enabled boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (organization_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.notification_devices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  token text NOT NULL UNIQUE,
  platform text NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.notification_push_deliveries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  notification_id uuid NOT NULL REFERENCES public.notifications(id) ON DELETE CASCADE,
  device_id uuid NOT NULL REFERENCES public.notification_devices(id) ON DELETE CASCADE,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'sent', 'failed')),
  attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
  last_error text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (notification_id, device_id)
);

ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_devices ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS notifications_read_own ON public.notifications;
CREATE POLICY notifications_read_own
ON public.notifications
FOR SELECT
TO authenticated
USING (
  user_id = (SELECT auth.uid())
  AND private.is_active_organization_member(organization_id)
);

DROP POLICY IF EXISTS notification_preferences_read_own ON public.notification_preferences;
CREATE POLICY notification_preferences_read_own
ON public.notification_preferences
FOR SELECT
TO authenticated
USING (
  user_id = (SELECT auth.uid())
  AND private.is_active_organization_member(organization_id)
);

DROP POLICY IF EXISTS notification_preferences_insert_own ON public.notification_preferences;
CREATE POLICY notification_preferences_insert_own
ON public.notification_preferences
FOR INSERT
TO authenticated
WITH CHECK (
  user_id = (SELECT auth.uid())
  AND private.is_active_organization_member(organization_id)
);

DROP POLICY IF EXISTS notification_preferences_update_own ON public.notification_preferences;
CREATE POLICY notification_preferences_update_own
ON public.notification_preferences
FOR UPDATE
TO authenticated
USING (
  user_id = (SELECT auth.uid())
  AND private.is_active_organization_member(organization_id)
)
WITH CHECK (
  user_id = (SELECT auth.uid())
  AND private.is_active_organization_member(organization_id)
);

DROP POLICY IF EXISTS notification_devices_read_own ON public.notification_devices;
CREATE POLICY notification_devices_read_own
ON public.notification_devices
FOR SELECT
TO authenticated
USING (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS notification_devices_insert_own ON public.notification_devices;
CREATE POLICY notification_devices_insert_own
ON public.notification_devices
FOR INSERT
TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS notification_devices_update_own ON public.notification_devices;
CREATE POLICY notification_devices_update_own
ON public.notification_devices
FOR UPDATE
TO authenticated
USING (user_id = (SELECT auth.uid()))
WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS notification_devices_delete_own ON public.notification_devices;
CREATE POLICY notification_devices_delete_own
ON public.notification_devices
FOR DELETE
TO authenticated
USING (user_id = (SELECT auth.uid()));

GRANT SELECT ON public.notifications TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.notification_preferences TO authenticated;
GRANT SELECT ON public.notification_devices TO authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.notifications FROM anon, authenticated;
REVOKE ALL ON public.notification_push_deliveries FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.notification_push_deliveries TO service_role;

CREATE OR REPLACE FUNCTION public.mark_notification_read(p_notification_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  UPDATE public.notifications
  SET read_at = coalesce(read_at, now())
  WHERE id = p_notification_id
    AND user_id = (SELECT auth.uid())
    AND private.is_active_organization_member(organization_id);
END;
$function$;

CREATE OR REPLACE FUNCTION public.mark_all_notifications_read(
  p_organization_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF NOT private.is_active_organization_member(p_organization_id) THEN
    RAISE EXCEPTION 'Active organization membership required.';
  END IF;

  UPDATE public.notifications
  SET read_at = now()
  WHERE organization_id = p_organization_id
    AND user_id = (SELECT auth.uid())
    AND read_at IS NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.register_notification_device(
  p_token text,
  p_platform text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_user_id uuid := (SELECT auth.uid());
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'Authentication is required.';
  END IF;
  IF p_token IS NULL OR length(btrim(p_token)) < 32
     OR length(btrim(p_token)) > 4096
     OR p_platform IS NULL
     OR p_platform NOT IN ('android', 'ios', 'web') THEN
    RAISE EXCEPTION 'A valid push token and platform are required.';
  END IF;

  DELETE FROM public.notification_devices
  WHERE token = btrim(p_token)
    AND user_id <> v_user_id;

  INSERT INTO public.notification_devices (
    user_id, token, platform, updated_at
  )
  VALUES (
    v_user_id, btrim(p_token), p_platform, now()
  )
  ON CONFLICT (token) DO UPDATE
  SET user_id = EXCLUDED.user_id,
      platform = EXCLUDED.platform,
      updated_at = now();
END;
$function$;

CREATE OR REPLACE FUNCTION public.manage_organization_member(
  p_organization_id uuid,
  p_member_id uuid,
  p_full_name text,
  p_roles text[],
  p_is_active boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_actor_id uuid := (SELECT auth.uid());
  v_role text;
  v_target_was_admin boolean;
BEGIN
  IF v_actor_id IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.organization_members om
    JOIN public.organization_member_roles omr
      ON omr.organization_id = om.organization_id
     AND omr.user_id = om.user_id
    WHERE om.organization_id = p_organization_id
      AND om.user_id = v_actor_id
      AND om.is_active
      AND omr.role::text = 'admin'
  ) THEN
    RAISE EXCEPTION 'Only an active organization administrator can manage members.';
  END IF;

  PERFORM 1
  FROM public.organizations o
  WHERE o.id = p_organization_id
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Organization does not exist.';
  END IF;

  IF v_actor_id IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.organization_members om
    JOIN public.organization_member_roles omr
      ON omr.organization_id = om.organization_id
     AND omr.user_id = om.user_id
    WHERE om.organization_id = p_organization_id
      AND om.user_id = v_actor_id
      AND om.is_active
      AND omr.role::text = 'admin'
  ) THEN
    RAISE EXCEPTION 'Only an active organization administrator can manage members.';
  END IF;

  IF p_member_id IS NULL
     OR p_full_name IS NULL
     OR length(btrim(p_full_name)) NOT BETWEEN 1 AND 120
     OR p_roles IS NULL
     OR cardinality(p_roles) = 0
     OR cardinality(p_roles) <> (
       SELECT count(DISTINCT requested.role)
       FROM unnest(p_roles) AS requested(role)
     )
     OR p_is_active IS NULL
     OR EXISTS (
       SELECT 1
       FROM unnest(p_roles) AS requested(role)
       WHERE requested.role NOT IN ('admin', 'approver', 'cashier', 'employee')
     ) THEN
    RAISE EXCEPTION 'Member name and at least one valid organization role are required.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.id = p_member_id
      AND NOT p.is_active
  ) THEN
    RAISE EXCEPTION 'This user account is globally deactivated and cannot be added to an organization.';
  END IF;

  SELECT EXISTS (
    SELECT 1
    FROM public.organization_members om
    JOIN public.organization_member_roles omr
      ON omr.organization_id = om.organization_id
     AND omr.user_id = om.user_id
    WHERE om.organization_id = p_organization_id
      AND om.user_id = p_member_id
      AND om.is_active
      AND omr.role::text = 'admin'
  ) INTO v_target_was_admin;

  IF v_target_was_admin
     AND (NOT p_is_active OR NOT ('admin' = ANY(p_roles)))
     AND NOT EXISTS (
       SELECT 1
       FROM public.organization_members om
       JOIN public.organization_member_roles omr
         ON omr.organization_id = om.organization_id
        AND omr.user_id = om.user_id
       WHERE om.organization_id = p_organization_id
         AND om.user_id <> p_member_id
         AND om.is_active
         AND omr.role::text = 'admin'
     ) THEN
    RAISE EXCEPTION 'The organization must have at least one active administrator.';
  END IF;

  INSERT INTO public.profiles (id, full_name, is_active)
  VALUES (p_member_id, btrim(p_full_name), true)
  ON CONFLICT (id) DO UPDATE
  SET full_name = EXCLUDED.full_name;

  INSERT INTO public.organization_members (
    organization_id, user_id, is_active
  )
  VALUES (
    p_organization_id, p_member_id, p_is_active
  )
  ON CONFLICT (organization_id, user_id) DO UPDATE
  SET is_active = EXCLUDED.is_active;

  DELETE FROM public.organization_member_roles
  WHERE organization_id = p_organization_id
    AND user_id = p_member_id;

  FOREACH v_role IN ARRAY p_roles
  LOOP
    INSERT INTO public.organization_member_roles (
      organization_id, user_id, role
    )
    VALUES (
      p_organization_id,
      p_member_id,
      v_role::public.organization_member_role
    );
  END LOOP;

  INSERT INTO public.audit_logs (
    organization_id, actor_id, action, entity_type, entity_id, metadata
  )
  VALUES (
    p_organization_id,
    v_actor_id,
    CASE WHEN p_is_active THEN 'organization_member_updated'
         ELSE 'organization_member_deactivated' END,
    'organization_member',
    p_member_id,
    jsonb_build_object(
      'full_name', btrim(p_full_name),
      'roles', p_roles,
      'is_active', p_is_active
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.mark_notification_read(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.mark_all_notifications_read(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.register_notification_device(text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.manage_organization_member(uuid, uuid, text, text[], boolean)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_notification_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_all_notifications_read(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.register_notification_device(text, text)
  TO authenticated;
GRANT EXECUTE ON FUNCTION public.manage_organization_member(uuid, uuid, text, text[], boolean)
  TO authenticated;

CREATE OR REPLACE FUNCTION public.create_cashly_notification(
  p_organization_id uuid,
  p_user_id uuid,
  p_category text,
  p_title text,
  p_body text,
  p_entity_type text,
  p_entity_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  IF p_user_id IS NULL
     OR p_category NOT IN ('requests', 'expenses', 'cash')
     OR NOT EXISTS (
       SELECT 1
       FROM public.organization_members om
       WHERE om.organization_id = p_organization_id
         AND om.user_id = p_user_id
         AND om.is_active
     ) THEN
    RETURN;
  END IF;

  INSERT INTO public.notifications (
    organization_id, user_id, category, title, body, entity_type, entity_id
  )
  VALUES (
    p_organization_id, p_user_id, p_category, p_title, p_body,
    p_entity_type, p_entity_id
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.create_cashly_notification(uuid, uuid, text, text, text, text, uuid)
  FROM PUBLIC, anon, authenticated;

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
        v_label || ' was submitted for review.',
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
        'A new expense report was submitted for review.',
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

CREATE OR REPLACE FUNCTION public.notify_cash_disbursement()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  PERFORM public.create_cashly_notification(
    NEW.organization_id,
    NEW.received_by,
    'cash',
    'Cash disbursed',
    'A cash disbursement has been recorded for your allocation.',
    'cash_allocation',
    NEW.allocation_id
  );
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.notify_cash_return()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  PERFORM public.create_cashly_notification(
    NEW.organization_id,
    NEW.received_from,
    'cash',
    'Cash return recorded',
    'A cash return has been recorded against your expense report.',
    'expense_report',
    NEW.expense_report_id
  );
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS cash_request_notification_trigger
  ON public.petty_cash_requests;
CREATE TRIGGER cash_request_notification_trigger
AFTER INSERT OR UPDATE OF status ON public.petty_cash_requests
FOR EACH ROW EXECUTE FUNCTION public.notify_cash_request_change();

DROP TRIGGER IF EXISTS expense_report_notification_trigger
  ON public.expense_reports;
CREATE TRIGGER expense_report_notification_trigger
AFTER INSERT OR UPDATE OF status ON public.expense_reports
FOR EACH ROW EXECUTE FUNCTION public.notify_expense_report_change();

DROP TRIGGER IF EXISTS cash_disbursement_notification_trigger
  ON public.cash_disbursements;
CREATE TRIGGER cash_disbursement_notification_trigger
AFTER INSERT ON public.cash_disbursements
FOR EACH ROW EXECUTE FUNCTION public.notify_cash_disbursement();

DROP TRIGGER IF EXISTS cash_return_notification_trigger
  ON public.cash_returns;
CREATE TRIGGER cash_return_notification_trigger
AFTER INSERT ON public.cash_returns
FOR EACH ROW EXECUTE FUNCTION public.notify_cash_return();

DO $publication$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime'
  ) AND NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'notifications'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
  END IF;
END;
$publication$;
