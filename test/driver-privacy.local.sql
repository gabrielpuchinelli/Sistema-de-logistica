-- Execute somente no PostgreSQL local descartável montado com o baseline do LoggiCore.
-- Este arquivo cria dados fictícios em uma transação revertida ao final.
BEGIN;

DO $$
BEGIN
    IF current_database() <> 'loggicore_driver_privacy_test' THEN
        RAISE EXCEPTION 'Banco local de teste inesperado';
    END IF;
END;
$$;

CREATE FUNCTION pg_temp.check_result(p_pass boolean, p_message text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_pass IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Falha: %', p_message;
    END IF;
END;
$$;

SELECT pg_temp.check_result(
    NOT has_function_privilege('anon', 'public.get_driver_details(text)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.update_driver(jsonb)', 'EXECUTE')
    AND NOT has_function_privilege('anon', 'public.update_driver_pix(text,text,text)', 'EXECUTE')
    AND has_function_privilege('authenticated', 'public.get_driver_details(text)', 'EXECUTE')
    AND has_function_privilege('authenticated', 'public.update_driver(jsonb)', 'EXECUTE')
    AND has_function_privilege('authenticated', 'public.update_driver_pix(text,text,text)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.get_driver_details(text)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.update_driver(jsonb)', 'EXECUTE')
    AND has_function_privilege('service_role', 'public.update_driver_pix(text,text,text)', 'EXECUTE'),
    'grants efetivos'
);

INSERT INTO auth.users(id) VALUES
    ('00000000-0000-0000-0000-000000000011'),
    ('00000000-0000-0000-0000-000000000012');
UPDATE public.profiles SET role = 'admin' WHERE id = '00000000-0000-0000-0000-000000000011';
INSERT INTO public.drivers(id, payload) VALUES
    ('legado-ficticio', '{"id":"legado-ficticio","nome":"Legado","telefone":"teste","veiculo":"Moto","status":"Ativo","etiquetaPublica":"legado"}');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000012', true);

DO $$
DECLARE
    v_result jsonb;
    v_private_key text;
    v_public jsonb := '{"id":"entregador-ficticio","nome":"Ficticio","telefone":"teste","veiculo":"Moto","status":"Ativo","etiquetaPublica":"preservar"}';
BEGIN
    v_result := public.register_driver(v_public, '{
        "cpf":"cpf-ficticio","cnh":"cnh-ficticia","endereco":"endereco-ficticio","email":"email-ficticio",
        "pixTipo":"aleatoria","pixChave":"pix-ficticio","docIdentidade":"entregador-ficticio/identidade.pdf",
        "docResidencia":"entregador-ficticio/residencia.pdf"
    }');
    PERFORM pg_temp.check_result(v_result = v_public, 'cadastro inicial do operador retorna somente dados públicos');
    BEGIN
        PERFORM public.get_driver_details('entregador-ficticio');
        RAISE EXCEPTION 'Consulta privada permitida ao operador';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    FOREACH v_private_key IN ARRAY ARRAY[
        'cpf', 'cnh', 'endereco', 'email', 'pixTipo', 'pixChave', 'docIdentidade', 'docResidencia'
    ] LOOP
        BEGIN
            PERFORM public.update_driver(
                '{"id":"entregador-ficticio","nome":"Nao deve persistir"}'::jsonb
                || jsonb_build_object(v_private_key, 'valor-ficticio')
            );
            RAISE EXCEPTION 'O operador pôde enviar campo privado: %', v_private_key;
        EXCEPTION WHEN insufficient_privilege THEN NULL;
        END;
    END LOOP;
    BEGIN
        PERFORM public.update_driver_pix('entregador-ficticio', 'aleatoria', 'outra-chave-de-teste');
        RAISE EXCEPTION 'Alteração de Pix permitida ao operador';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    v_result := public.update_driver('{"id":"entregador-ficticio","telefone":"alterado"}');
    PERFORM pg_temp.check_result(
        v_result = '{"id":"entregador-ficticio","nome":"Ficticio","telefone":"alterado","veiculo":"Moto","status":"Ativo"}',
        'edição parcial e retorno exclusivamente operacional'
    );
    v_result := public.update_driver('{"id":"entregador-ficticio","status":"Inativo"}');
    PERFORM pg_temp.check_result(v_result->>'status' = 'Inativo', 'inativação');
    v_result := public.update_driver('{"id":"entregador-ficticio","status":"Ativo"}');
    PERFORM pg_temp.check_result(v_result->>'status' = 'Ativo', 'reativação');
    v_result := public.update_driver('{"id":"legado-ficticio","status":"Inativo"}');
    PERFORM pg_temp.check_result(
        v_result = '{"id":"legado-ficticio","nome":"Legado","telefone":"teste","veiculo":"Moto","status":"Inativo"}',
        'registro legado sem linha privada'
    );
    BEGIN
        PERFORM public.update_driver('{"id":"entregador-ficticio","status":"Invalido"}');
        RAISE EXCEPTION 'Status inválido aceito';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'Dados do entregador invalidos' THEN RAISE; END IF;
    END;
END;
$$;

RESET ROLE;
SELECT pg_temp.check_result(
    (SELECT payload FROM public.driver_private WHERE id = 'entregador-ficticio') = '{
        "cpf":"cpf-ficticio","cnh":"cnh-ficticia","endereco":"endereco-ficticio","email":"email-ficticio",
        "pixTipo":"aleatoria","pixChave":"pix-ficticio","docIdentidade":"entregador-ficticio/identidade.pdf",
        "docResidencia":"entregador-ficticio/residencia.pdf"
    }'::jsonb,
    'oito campos privados permanecem intactos após operações do operador'
);
SELECT pg_temp.check_result(
    NOT EXISTS (SELECT 1 FROM public.driver_private WHERE id = 'legado-ficticio')
    AND (SELECT payload->>'etiquetaPublica' FROM public.drivers WHERE id = 'legado-ficticio') = 'legado',
    'operador não cria linha privada e preserva chaves públicas legadas'
);

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000011', true);

DO $$
DECLARE
    v_before jsonb;
    v_result jsonb;
BEGIN
    v_before := public.get_driver_details('entregador-ficticio');
    PERFORM pg_temp.check_result(
        v_before->>'docIdentidade' = 'entregador-ficticio/identidade.pdf'
        AND v_before->>'etiquetaPublica' = 'preservar',
        'consulta administrativa inclui documento e campo público legado'
    );

    v_result := public.update_driver('{"id":"entregador-ficticio","email":"novo-email-ficticio","endereco":null,"telefone":""}');
    PERFORM pg_temp.check_result(
        v_result = v_before || '{"email":"novo-email-ficticio","endereco":"","telefone":""}'::jsonb,
        'edição administrativa altera somente o enviado e respeita limpezas explícitas'
    );
    v_result := public.update_driver('{"id":"entregador-ficticio","nome":"Nome ficticio atualizado"}');
    PERFORM pg_temp.check_result(
        v_result->>'docIdentidade' = 'entregador-ficticio/identidade.pdf'
        AND v_result->>'docResidencia' = 'entregador-ficticio/residencia.pdf',
        'edição sem anexos preserva os dois documentos'
    );
    v_result := public.update_driver('{"id":"legado-ficticio","cnh":"legacy-ficticia"}');
    PERFORM pg_temp.check_result(
        v_result->>'cnh' = 'legacy-ficticia' AND v_result->>'etiquetaPublica' = 'legado',
        'edição administrativa cria dados privados ausentes sem apagar os públicos'
    );

    BEGIN
        PERFORM public.update_driver('{"id":"entregador-ficticio","nome":"Nao deve persistir","cpf":{"valor":"ficticio"}}');
        RAISE EXCEPTION 'Tipo de campo privado inválido aceito';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'Dados privados do entregador invalidos' THEN RAISE; END IF;
    END;
    PERFORM pg_temp.check_result(
        public.get_driver_details('entregador-ficticio')->>'nome' = 'Nome ficticio atualizado',
        'a edição inválida não persistiu a alteração pública'
    );

    BEGIN
        PERFORM public.update_driver_pix('entregador-ficticio', 'invalido', 'pix-ficticio');
        RAISE EXCEPTION 'Tipo Pix inválido aceito';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'Tipo de chave Pix inválido' THEN RAISE; END IF;
    END;
    BEGIN
        PERFORM public.update_driver_pix('entregador-ficticio', NULL, 'pix-ficticio');
        RAISE EXCEPTION 'Tipo Pix ausente aceito com chave preenchida';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'Tipo de chave Pix inválido' THEN RAISE; END IF;
    END;
    PERFORM public.update_driver_pix('entregador-ficticio', 'aleatoria', 'novo-pix-ficticio');
    v_result := public.get_driver_details('entregador-ficticio');
    PERFORM pg_temp.check_result(
        v_result->>'pixChave' = 'novo-pix-ficticio' AND v_result->>'cpf' = 'cpf-ficticio',
        'admin atualiza Pix sem alterar os demais campos'
    );
    PERFORM public.update_driver_pix('entregador-ficticio', NULL, NULL);
    v_result := public.get_driver_details('entregador-ficticio');
    PERFORM pg_temp.check_result(
        v_result->>'pixTipo' = '' AND v_result->>'pixChave' = '',
        'admin limpa Pix explicitamente'
    );
END;
$$;

SELECT set_config('request.jwt.claim.sub', '', true);

DO $$
BEGIN
    BEGIN
        PERFORM public.get_driver_details('entregador-ficticio');
        RAISE EXCEPTION 'Sessão sem identidade leu dados';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.update_driver('{"id":"entregador-ficticio","status":"Inativo"}');
        RAISE EXCEPTION 'Sessão sem identidade editou cadastro';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        PERFORM public.update_driver_pix('entregador-ficticio', NULL, NULL);
        RAISE EXCEPTION 'Sessão sem identidade editou Pix';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
$$;

RESET ROLE;
SELECT 'Testes das RPCs de entregadores passaram' AS resultado;
ROLLBACK;
