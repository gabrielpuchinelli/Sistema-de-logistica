-- Confira o identificador do projeto Supabase da unidade antes de abrir o SQL Editor.
-- Retorna metadados de segurança, sem consultar funcionários ou documentos.
BEGIN TRANSACTION READ ONLY;

SELECT n.nspname AS esquema, c.relname AS tabela,
       c.relrowsecurity AS rls_habilitada, c.relforcerowsecurity AS rls_forcada
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE (n.nspname, c.relname) IN (('public', 'employees'), ('storage', 'objects'));

SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
FROM pg_policies
WHERE (schemaname, tablename) IN (('public', 'employees'), ('storage', 'objects'))
ORDER BY schemaname, tablename, policyname;

SELECT papel, operacao, has_table_privilege(papel, 'public.employees', operacao) AS concedido
FROM (VALUES ('anon'), ('authenticated')) AS papeis(papel)
CROSS JOIN (VALUES ('SELECT'), ('INSERT'), ('UPDATE'), ('DELETE')) AS operacoes(operacao)
ORDER BY papel, operacao;

SELECT id, public, file_size_limit, allowed_mime_types
FROM storage.buckets
WHERE id = 'employee-docs';

SELECT pg_get_functiondef(to_regprocedure('public.current_app_role()')) AS definicao_do_papel;

ROLLBACK;
