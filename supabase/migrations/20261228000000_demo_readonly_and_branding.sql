-- Demo read-only role and organization branding.
-- The visitor role is deliberately enforced at the database boundary as well
-- as at the application proxy: hiding UI controls alone is not authorization.

CREATE OR REPLACE FUNCTION public.is_demo_readonly_user()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles p
    WHERE p.id = (SELECT auth.uid())
      AND p.role = 'visitante'
  );
$$;

REVOKE ALL ON FUNCTION public.is_demo_readonly_user() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_demo_readonly_user() TO authenticated;

ALTER TABLE public.organization_settings
  ADD COLUMN IF NOT EXISTS company_name text,
  ADD COLUMN IF NOT EXISTS logo_url text;

COMMENT ON COLUMN public.organization_settings.company_name IS
  'Nome de marca exibido na interface da organização.';
COMMENT ON COLUMN public.organization_settings.logo_url IS
  'URL pública da logo exibida na interface da organização.';

-- Restrictive policies are ANDed with all permissive policies. This prevents
-- an older FOR ALL / USING (true) policy from accidentally granting writes.
DO $$
DECLARE
  t record;
BEGIN
  FOR t IN
    SELECT c.relname
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relrowsecurity = true
  LOOP
    EXECUTE format(
      'DROP POLICY IF EXISTS demo_readonly_block_insert ON public.%I',
      t.relname
    );
    EXECUTE format(
      'CREATE POLICY demo_readonly_block_insert ON public.%I AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (NOT public.is_demo_readonly_user())',
      t.relname
    );

    EXECUTE format(
      'DROP POLICY IF EXISTS demo_readonly_block_update ON public.%I',
      t.relname
    );
    EXECUTE format(
      'CREATE POLICY demo_readonly_block_update ON public.%I AS RESTRICTIVE FOR UPDATE TO authenticated USING (NOT public.is_demo_readonly_user()) WITH CHECK (NOT public.is_demo_readonly_user())',
      t.relname
    );

    EXECUTE format(
      'DROP POLICY IF EXISTS demo_readonly_block_delete ON public.%I',
      t.relname
    );
    EXECUTE format(
      'CREATE POLICY demo_readonly_block_delete ON public.%I AS RESTRICTIVE FOR DELETE TO authenticated USING (NOT public.is_demo_readonly_user())',
      t.relname
    );
  END LOOP;
END $$;

-- Triggers also protect writes performed inside SECURITY DEFINER RPCs, where
-- ordinary RLS policies may be bypassed. Service-role/background operations
-- have no authenticated user id and remain unaffected.
CREATE OR REPLACE FUNCTION public.prevent_demo_readonly_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL
     AND public.is_demo_readonly_user() THEN
    RAISE EXCEPTION 'Acesso de demonstração: operação somente leitura.'
      USING ERRCODE = '42501';
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

DO $$
DECLARE
  t record;
BEGIN
  FOR t IN
    SELECT c.relname
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relname NOT IN ('schema_migrations')
  LOOP
    EXECUTE format(
      'DROP TRIGGER IF EXISTS prevent_demo_readonly_write ON public.%I',
      t.relname
    );
    EXECUTE format(
      'CREATE TRIGGER prevent_demo_readonly_write BEFORE INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.prevent_demo_readonly_write()',
      t.relname
    );
  END LOOP;
END $$;

-- Branding bucket. Files are public for display; only organization admins can
-- upload, replace or delete objects. The bucket path is scoped by org UUID.
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'organization-branding',
  'organization-branding',
  true,
  2097152,
  ARRAY['image/png', 'image/jpeg', 'image/webp', 'image/svg+xml']
)
ON CONFLICT (id) DO UPDATE
SET public = EXCLUDED.public,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

DROP POLICY IF EXISTS organization_branding_admin_insert ON storage.objects;
CREATE POLICY organization_branding_admin_insert
  ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id <> 'organization-branding'
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  );

DROP POLICY IF EXISTS organization_branding_admin_update ON storage.objects;
CREATE POLICY organization_branding_admin_update
  ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (
    bucket_id <> 'organization-branding'
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  )
  WITH CHECK (
    bucket_id <> 'organization-branding'
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  );

DROP POLICY IF EXISTS organization_branding_admin_delete ON storage.objects;
CREATE POLICY organization_branding_admin_delete
  ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
  USING (
    bucket_id <> 'organization-branding'
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  );


-- Storage is outside the public schema and needs its own write restrictions.
DROP POLICY IF EXISTS storage_demo_readonly_block_insert ON storage.objects;
CREATE POLICY storage_demo_readonly_block_insert
  ON storage.objects AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (NOT public.is_demo_readonly_user());

DROP POLICY IF EXISTS storage_demo_readonly_block_update ON storage.objects;
CREATE POLICY storage_demo_readonly_block_update
  ON storage.objects AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (NOT public.is_demo_readonly_user())
  WITH CHECK (NOT public.is_demo_readonly_user());

DROP POLICY IF EXISTS storage_demo_readonly_block_delete ON storage.objects;
CREATE POLICY storage_demo_readonly_block_delete
  ON storage.objects AS RESTRICTIVE FOR DELETE TO authenticated
  USING (NOT public.is_demo_readonly_user());

-- Permissive policies grant the intended upload operations to organization admins;
-- the restrictive policies above and below remain mandatory additional checks.
DROP POLICY IF EXISTS organization_branding_admin_insert_allow ON storage.objects;
CREATE POLICY organization_branding_admin_insert_allow
  ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'organization-branding'
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  );

DROP POLICY IF EXISTS organization_branding_admin_update_allow ON storage.objects;
CREATE POLICY organization_branding_admin_update_allow
  ON storage.objects FOR UPDATE TO authenticated
  USING (
    bucket_id = 'organization-branding'
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  )
  WITH CHECK (
    bucket_id = 'organization-branding'
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  );

DROP POLICY IF EXISTS organization_branding_admin_delete_allow ON storage.objects;
CREATE POLICY organization_branding_admin_delete_allow
  ON storage.objects FOR DELETE TO authenticated
  USING (
    bucket_id = 'organization-branding'
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.role = 'admin'
        AND (storage.foldername(name))[1] = p.organization_id::text
    )
  );


-- Branding is stored separately from organization_settings because that table
-- contains provider API keys. Demo visitors must never read those credentials.
CREATE TABLE IF NOT EXISTS public.organization_branding (
  organization_id uuid PRIMARY KEY REFERENCES public.organizations(id) ON DELETE CASCADE,
  company_name text,
  logo_url text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.organization_branding ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS organization_branding_select ON public.organization_branding;
CREATE POLICY organization_branding_select
  ON public.organization_branding FOR SELECT TO authenticated
  USING (organization_id = public.get_user_org_id());

DROP POLICY IF EXISTS organization_branding_admin_insert ON public.organization_branding;
CREATE POLICY organization_branding_admin_insert
  ON public.organization_branding FOR INSERT TO authenticated
  WITH CHECK (
    organization_id = public.get_user_org_id()
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.organization_id = organization_branding.organization_id
        AND p.role = 'admin'
    )
  );

DROP POLICY IF EXISTS organization_branding_admin_update ON public.organization_branding;
CREATE POLICY organization_branding_admin_update
  ON public.organization_branding FOR UPDATE TO authenticated
  USING (
    organization_id = public.get_user_org_id()
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.organization_id = organization_branding.organization_id
        AND p.role = 'admin'
    )
  )
  WITH CHECK (
    organization_id = public.get_user_org_id()
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.organization_id = organization_branding.organization_id
        AND p.role = 'admin'
    )
  );

DROP POLICY IF EXISTS organization_branding_admin_delete ON public.organization_branding;
CREATE POLICY organization_branding_admin_delete
  ON public.organization_branding FOR DELETE TO authenticated
  USING (
    organization_id = public.get_user_org_id()
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = (SELECT auth.uid())
        AND p.organization_id = organization_branding.organization_id
        AND p.role = 'admin'
    )
  );

-- Do not expose organization-wide AI provider credentials to demo accounts.
DROP POLICY IF EXISTS organization_settings_demo_hide_secrets ON public.organization_settings;
CREATE POLICY organization_settings_demo_hide_secrets
  ON public.organization_settings AS RESTRICTIVE FOR SELECT TO authenticated
  USING (NOT public.is_demo_readonly_user());

-- Preserve any branding values from the initial version of this migration.
INSERT INTO public.organization_branding (organization_id, company_name, logo_url)
SELECT organization_id, company_name, logo_url
FROM public.organization_settings
WHERE company_name IS NOT NULL OR logo_url IS NOT NULL
ON CONFLICT (organization_id) DO UPDATE
SET company_name = EXCLUDED.company_name,
    logo_url = EXCLUDED.logo_url,
    updated_at = now();

-- The generic public-schema trigger loop above ran before this table existed.
DROP TRIGGER IF EXISTS prevent_demo_readonly_write ON public.organization_branding;
CREATE TRIGGER prevent_demo_readonly_write
  BEFORE INSERT OR UPDATE OR DELETE ON public.organization_branding
  FOR EACH ROW EXECUTE FUNCTION public.prevent_demo_readonly_write();

GRANT SELECT, INSERT, UPDATE, DELETE ON public.organization_branding TO authenticated;
