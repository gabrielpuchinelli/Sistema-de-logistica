-- Reproduz exclusivamente driver-docs.
-- employee-docs é criado pela migration existente 20261119000000_add_employee_docs.sql.
BEGIN;
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('driver-docs', 'driver-docs', false, 2097152, ARRAY['image/jpeg', 'image/png', 'application/pdf']);

CREATE POLICY driver_docs_delete ON storage.objects
FOR DELETE TO authenticated
USING (bucket_id = 'driver-docs' AND coalesce(public.current_app_role(), '') = 'admin');

CREATE POLICY driver_docs_insert ON storage.objects
FOR INSERT TO authenticated
WITH CHECK (bucket_id = 'driver-docs' AND coalesce(public.current_app_role(), '') IN ('admin', 'operador'));

CREATE POLICY driver_docs_select ON storage.objects
FOR SELECT TO authenticated
USING (bucket_id = 'driver-docs' AND coalesce(public.current_app_role(), '') = 'admin');

CREATE POLICY driver_docs_update ON storage.objects
FOR UPDATE TO authenticated
USING (bucket_id = 'driver-docs' AND coalesce(public.current_app_role(), '') = 'admin')
WITH CHECK (bucket_id = 'driver-docs' AND coalesce(public.current_app_role(), '') = 'admin');
COMMIT;
