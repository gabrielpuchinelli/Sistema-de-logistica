-- LoggiCore cliente02: fgsarfetymmnduswmgkd.
-- Revisar os catálogos do projeto alvo e executar somente após autorização.
BEGIN;

CREATE OR REPLACE FUNCTION public.get_driver_details(p_driver_id text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
    v_driver jsonb;
BEGIN
    IF auth.uid() IS NULL OR public.current_app_role() IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'Acesso negado' USING ERRCODE = '42501';
    END IF;

    SELECT d.payload || coalesce(dp.payload, '{}'::jsonb) || jsonb_build_object('id', d.id)
    INTO v_driver
    FROM public.drivers d
    LEFT JOIN public.driver_private dp ON dp.id = d.id
    WHERE d.id = p_driver_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Entregador nao encontrado';
    END IF;
    RETURN v_driver;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_driver(p_driver jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
    v_role text := public.current_app_role();
    v_operational_keys CONSTANT text[] := ARRAY['nome', 'telefone', 'veiculo', 'status'];
    v_private_keys CONSTANT text[] := ARRAY[
        'cpf', 'cnh', 'endereco', 'email', 'pixTipo', 'pixChave', 'docIdentidade', 'docResidencia'
    ];
    v_id text;
    v_public_patch jsonb;
    v_private_patch jsonb;
    v_public jsonb;
    v_private jsonb;
BEGIN
    IF auth.uid() IS NULL OR coalesce(v_role, '') NOT IN ('admin', 'operador') THEN
        RAISE EXCEPTION 'Acesso negado' USING ERRCODE = '42501';
    END IF;
    IF jsonb_typeof(p_driver) IS DISTINCT FROM 'object'
        OR jsonb_typeof(p_driver->'id') IS DISTINCT FROM 'string'
        OR nullif(btrim(p_driver->>'id'), '') IS NULL THEN
        RAISE EXCEPTION 'Identificador do entregador obrigatorio';
    END IF;
    v_id := p_driver->>'id';

    IF v_role = 'operador'
        AND (p_driver - 'id' - v_operational_keys) <> '{}'::jsonb THEN
        RAISE EXCEPTION 'Operador so pode editar dados operacionais' USING ERRCODE = '42501';
    END IF;
    IF (p_driver ? 'nome' AND (
            jsonb_typeof(p_driver->'nome') <> 'string'
            OR nullif(btrim(p_driver->>'nome'), '') IS NULL
        ))
        OR (p_driver ? 'telefone' AND jsonb_typeof(p_driver->'telefone') NOT IN ('string', 'null'))
        OR (p_driver ? 'veiculo' AND coalesce(p_driver->>'veiculo', '') NOT IN ('Moto', 'Carro', 'Van'))
        OR (p_driver ? 'status' AND coalesce(p_driver->>'status', '') NOT IN ('Ativo', 'Inativo')) THEN
        RAISE EXCEPTION 'Dados do entregador invalidos';
    END IF;
    v_public_patch := p_driver - 'id' - v_private_keys;

    -- Serializa edições do mesmo cadastro e mantém as chaves ausentes no formulário.
    SELECT d.payload INTO v_public
    FROM public.drivers d WHERE d.id = v_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Entregador nao encontrado';
    END IF;

    IF v_public_patch <> '{}'::jsonb THEN
        UPDATE public.drivers d
        SET payload = d.payload || v_public_patch
        WHERE d.id = v_id
        RETURNING d.payload INTO v_public;
    END IF;

    -- O operador recebe somente as chaves operacionais e nunca acessa driver_private.
    IF v_role = 'operador' THEN
        SELECT coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb)
        INTO v_public
        FROM jsonb_each(v_public) f
        WHERE f.key = ANY (v_operational_keys);

        RETURN v_public || jsonb_build_object('id', v_id);
    END IF;

    IF EXISTS (
        SELECT 1 FROM jsonb_each(p_driver) f
        WHERE f.key = ANY (v_private_keys)
          AND jsonb_typeof(f.value) NOT IN ('string', 'null')
    ) THEN
        RAISE EXCEPTION 'Dados privados do entregador invalidos';
    END IF;
    -- Omissão preserva o valor gravado. Null explícito limpa usando a convenção de string vazia.
    SELECT coalesce(jsonb_object_agg(f.key, coalesce(f.value, '')), '{}'::jsonb)
    INTO v_private_patch
    FROM jsonb_each_text(p_driver) f
    WHERE f.key = ANY (v_private_keys);

    IF v_private_patch <> '{}'::jsonb THEN
        INSERT INTO public.driver_private AS dp (id, payload)
        VALUES (v_id, v_private_patch)
        ON CONFLICT (id) DO UPDATE SET payload = dp.payload || EXCLUDED.payload
        RETURNING dp.payload INTO v_private;
    ELSE
        SELECT dp.payload INTO v_private
        FROM public.driver_private dp WHERE dp.id = v_id;
    END IF;

    RETURN v_public || coalesce(v_private, '{}'::jsonb) || jsonb_build_object('id', v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_driver_pix(p_driver_id text, p_pix_tipo text, p_pix_chave text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
BEGIN
    IF auth.uid() IS NULL OR public.current_app_role() IS DISTINCT FROM 'admin' THEN
        RAISE EXCEPTION 'Acesso negado' USING ERRCODE = '42501';
    END IF;

    IF coalesce(p_pix_chave, '') <> ''
        AND coalesce(p_pix_tipo, '') NOT IN ('cpf', 'cnpj', 'email', 'telefone', 'aleatoria') THEN
        RAISE EXCEPTION 'Tipo de chave Pix inválido';
    END IF;

    UPDATE public.driver_private dp
    SET payload = dp.payload || jsonb_build_object(
        'pixTipo', coalesce(p_pix_tipo, ''), 'pixChave', coalesce(p_pix_chave, '')
    )
    WHERE dp.id = p_driver_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Cadastro privado do entregador não encontrado';
    END IF;
END;
$$;

-- Os perfis da aplicação usam authenticated; cada função verifica o papel internamente.
REVOKE ALL ON FUNCTION public.get_driver_details(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_driver(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.update_driver_pix(text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_driver_details(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_driver(jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.update_driver_pix(text, text, text) TO authenticated, service_role;

COMMIT;
