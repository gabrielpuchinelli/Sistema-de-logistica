-- Somente para o LoggiCore cliente02, Supabase fgsarfetymmnduswmgkd.
-- Antes: guarde as definições, os grants e as políticas em local protegido, para recuperação.
-- Depois: compare com o esperado em driver-rpcs-aplicacao.md. Nenhuma RPC é chamada.
BEGIN TRANSACTION READ ONLY;

WITH esperadas(assinatura) AS (
    VALUES ('public.current_app_role()'),
           ('public.get_driver_details(text)'),
           ('public.update_driver(jsonb)'),
           ('public.update_driver_pix(text,text,text)'),
           ('public.register_driver(jsonb,jsonb)')
)
SELECT e.assinatura, p.oid IS NOT NULL AS existe,
       pg_get_userbyid(p.proowner) AS proprietario,
       p.prosecdef AS security_definer, p.proconfig AS configuracao,
       has_function_privilege('anon', p.oid, 'EXECUTE') AS anon_executa,
       has_function_privilege('authenticated', p.oid, 'EXECUTE') AS authenticated_executa,
       has_function_privilege('service_role', p.oid, 'EXECUTE') AS service_role_executa,
       p.proacl AS acl_explicita, pg_get_functiondef(p.oid) AS definicao
FROM esperadas e
LEFT JOIN pg_proc p ON p.oid = to_regprocedure(e.assinatura)
ORDER BY e.assinatura;

-- Privilégio padrão de execução para PUBLIC também é relevante quando a ACL é NULL.
SELECT p.oid::regprocedure AS assinatura, acl.grantee, acl.grantor,
       acl.privilege_type, acl.is_grantable
FROM pg_proc p
CROSS JOIN LATERAL aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) acl
WHERE p.oid IN (
    to_regprocedure('public.get_driver_details(text)'),
    to_regprocedure('public.update_driver(jsonb)'),
    to_regprocedure('public.update_driver_pix(text,text,text)'),
    to_regprocedure('public.register_driver(jsonb,jsonb)')
)
ORDER BY assinatura, acl.grantee, acl.privilege_type;

SELECT count(*) AS registros_com_chave_privada_no_payload_publico
FROM public.drivers
WHERE payload ?| ARRAY['cpf', 'cnh', 'endereco', 'email', 'pixTipo',
                       'pixChave', 'docIdentidade', 'docResidencia'];

SELECT id, public AS publico
FROM storage.buckets WHERE id = 'driver-docs';

SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
FROM pg_policies
WHERE (schemaname, tablename) IN (
    ('public', 'drivers'), ('public', 'driver_private'), ('storage', 'objects')
)
ORDER BY schemaname, tablename, policyname;

ROLLBACK;
