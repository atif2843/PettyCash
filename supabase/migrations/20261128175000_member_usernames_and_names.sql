ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS first_name text,
  ADD COLUMN IF NOT EXISTS last_name text,
  ADD COLUMN IF NOT EXISTS username text;

UPDATE public.profiles AS profile
SET first_name = COALESCE(
      NULLIF(BTRIM(profile.first_name), ''),
      NULLIF(SPLIT_PART(BTRIM(COALESCE(profile.full_name, '')), ' ', 1), ''),
      'User'
    ),
    last_name = COALESCE(
      NULLIF(BTRIM(profile.last_name), ''),
      REGEXP_REPLACE(
        BTRIM(COALESCE(profile.full_name, '')),
        '^[^[:space:]]+[[:space:]]*',
        ''
      ),
      ''
    )
WHERE profile.first_name IS NULL
   OR profile.last_name IS NULL;

UPDATE public.profiles AS profile
SET username = COALESCE(
      NULLIF(
        SUBSTR(
          REGEXP_REPLACE(
            LOWER(SPLIT_PART(COALESCE(auth_user.email, ''), '@', 1)),
            '[^a-z0-9._-]',
            '_',
            'g'
          ),
          1,
          18
        ),
        ''
      ),
      'user'
    ) || '_' || SUBSTR(REPLACE(profile.id::text, '-', ''), 1, 8)
FROM auth.users AS auth_user
WHERE auth_user.id = profile.id
  AND profile.username IS NULL;

UPDATE public.profiles
SET username = 'user_' || SUBSTR(REPLACE(id::text, '-', ''), 1, 8)
WHERE username IS NULL;

ALTER TABLE public.profiles
  ALTER COLUMN first_name SET NOT NULL,
  ALTER COLUMN last_name SET NOT NULL,
  ALTER COLUMN username SET NOT NULL,
  ADD CONSTRAINT profiles_username_format_check
    CHECK (username ~ '^[a-z0-9._-]{3,30}$');

CREATE UNIQUE INDEX profiles_username_unique_idx
  ON public.profiles (LOWER(username));

CREATE OR REPLACE FUNCTION public.populate_profile_member_fields()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
DECLARE
  v_full_name text := BTRIM(COALESCE(NEW.full_name, ''));
BEGIN
  IF NEW.first_name IS NULL OR BTRIM(NEW.first_name) = '' THEN
    NEW.first_name := COALESCE(
      NULLIF(SPLIT_PART(v_full_name, ' ', 1), ''),
      'User'
    );
  END IF;
  IF NEW.last_name IS NULL THEN
    NEW.last_name := REGEXP_REPLACE(
      v_full_name,
      '^[^[:space:]]+[[:space:]]*',
      ''
    );
  END IF;
  IF NEW.username IS NULL OR BTRIM(NEW.username) = '' THEN
    NEW.username := 'user_' || SUBSTR(
      REPLACE(GEN_RANDOM_UUID()::text, '-', ''),
      1,
      12
    );
  END IF;
  NEW.username := LOWER(BTRIM(NEW.username));
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS profiles_populate_member_fields ON public.profiles;
CREATE TRIGGER profiles_populate_member_fields
BEFORE INSERT ON public.profiles
FOR EACH ROW
EXECUTE FUNCTION public.populate_profile_member_fields();

CREATE OR REPLACE FUNCTION public.manage_organization_member_profile(
  p_organization_id uuid,
  p_member_id uuid,
  p_first_name text,
  p_last_name text,
  p_username text,
  p_roles text[],
  p_is_active boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_first_name text := BTRIM(COALESCE(p_first_name, ''));
  v_last_name text := BTRIM(COALESCE(p_last_name, ''));
  v_username text := LOWER(BTRIM(COALESCE(p_username, '')));
  v_full_name text;
BEGIN
  IF v_first_name = ''
     OR LENGTH(v_first_name) > 60
     OR v_last_name = ''
     OR LENGTH(v_last_name) > 60
     OR LENGTH(v_first_name || ' ' || v_last_name) > 120
     OR v_username !~ '^[a-z0-9._-]{3,30}$' THEN
    RAISE EXCEPTION 'Enter valid first and last names and a username.';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.profiles AS profile
    WHERE LOWER(profile.username) = v_username
      AND profile.id <> p_member_id
  ) THEN
    RAISE EXCEPTION 'That username is already in use.';
  END IF;

  v_full_name := CONCAT_WS(' ', v_first_name, NULLIF(v_last_name, ''));

  INSERT INTO public.profiles (
    id, full_name, first_name, last_name, username, is_active
  )
  VALUES (
    p_member_id,
    v_full_name,
    v_first_name,
    v_last_name,
    v_username,
    true
  )
  ON CONFLICT (id) DO UPDATE
  SET full_name = EXCLUDED.full_name,
      first_name = EXCLUDED.first_name,
      last_name = EXCLUDED.last_name,
      username = EXCLUDED.username;

  PERFORM public.manage_organization_member(
    p_organization_id,
    p_member_id,
    v_full_name,
    p_roles,
    p_is_active
  );

  UPDATE public.profiles
  SET first_name = v_first_name,
      last_name = v_last_name,
      username = v_username
  WHERE id = p_member_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'The member profile could not be updated.';
  END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.manage_organization_member_profile(
  uuid, uuid, text, text, text, text[], boolean
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.manage_organization_member_profile(
  uuid, uuid, text, text, text, text[], boolean
) TO authenticated;
