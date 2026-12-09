-- Executar após a migração de privacidade dos entregadores de 07/12/2026.
-- A tarifa de Bicicleta vem de app_settings e é definida pelo administrador.
-- Saídas existentes mantêm a tarifa gravada, inclusive após mudanças de configuração.
BEGIN;

CREATE OR REPLACE FUNCTION public.register_driver(p_driver jsonb, p_private jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
    v_role text := public.current_app_role();
    v_id text;
    v_doc_id text;
    v_doc_res text;
    v_private jsonb;
begin
    if coalesce(v_role, '') not in ('admin', 'operador') then
        raise exception 'Usuario sem permissao para cadastrar entregadores';
    end if;
    if jsonb_typeof(p_driver) is distinct from 'object'
        or jsonb_typeof(p_private) is distinct from 'object' then
        raise exception 'Dados do entregador invalidos';
    end if;
    if p_driver ?| array['cpf', 'cnh', 'endereco', 'email', 'pixTipo', 'pixChave',
                         'docIdentidade', 'docResidencia'] then
        raise exception 'Dados do entregador invalidos';
    end if;

    v_id := p_driver->>'id';
    if nullif(btrim(v_id), '') is null
        or nullif(btrim(p_driver->>'nome'), '') is null
        or coalesce(p_driver->>'veiculo', '') not in ('Moto', 'Carro', 'Van', 'Bicicleta')
        or coalesce(p_driver->>'status', '') not in ('Ativo', 'Inativo') then
        raise exception 'Dados do entregador invalidos';
    end if;

    v_doc_id := coalesce(p_private->>'docIdentidade', '');
    v_doc_res := coalesce(p_private->>'docResidencia', '');
    if (v_doc_id <> '' and left(v_doc_id, length(v_id) + 1) <> v_id || '/')
        or (v_doc_res <> '' and left(v_doc_res, length(v_id) + 1) <> v_id || '/') then
        raise exception 'Documento invalido';
    end if;

    v_private := jsonb_build_object(
        'cpf', coalesce(p_private->>'cpf', ''),
        'cnh', coalesce(p_private->>'cnh', ''),
        'endereco', coalesce(p_private->>'endereco', ''),
        'email', coalesce(p_private->>'email', ''),
        'pixTipo', coalesce(p_private->>'pixTipo', ''),
        'pixChave', coalesce(p_private->>'pixChave', ''),
        'docIdentidade', v_doc_id,
        'docResidencia', v_doc_res
    );

    insert into public.drivers (id, payload) values (v_id, p_driver);
    insert into public.driver_private (id, payload) values (v_id, v_private);

    return p_driver;
end;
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
        OR (p_driver ? 'veiculo' AND coalesce(p_driver->>'veiculo', '') NOT IN ('Moto', 'Carro', 'Van', 'Bicicleta'))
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

CREATE OR REPLACE FUNCTION public.create_route(p_route jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
    v_role text := public.current_app_role();
    v_route_date date;
    v_route_id text := p_route->>'id';
    v_company text := p_route->>'empresa';
    v_quantity numeric;
    v_available numeric;
    v_driver jsonb;
    v_settings jsonb;
    v_vehicle_key text;
    v_expected_price numeric;
begin
    if coalesce(v_role, '') not in ('admin', 'operador') then
        raise exception 'Usuario sem permissao para registrar saidas';
    end if;
    if jsonb_typeof(p_route) <> 'object'
        or nullif(v_route_id, '') is null
        or p_route->>'data' is null
        or p_route->>'driverId' is null then
        raise exception 'Dados obrigatorios da saida nao foram informados';
    end if;

    v_route_date := (p_route->>'data')::date;
    v_quantity := (p_route->>'saida')::numeric;
    if v_quantity is null or v_quantity <= 0 or v_quantity <> trunc(v_quantity) then
        raise exception 'A quantidade da saida deve ser um inteiro maior que zero';
    end if;

    select payload into v_driver
    from public.drivers
    where id = p_route->>'driverId';
    if v_driver is null or v_driver->>'status' is distinct from 'Ativo' then
        raise exception 'Entregador nao encontrado ou inativo';
    end if;

    v_vehicle_key := case lower(v_driver->>'veiculo')
        when 'moto' then 'moto'
        when 'carro' then 'carro'
        when 'van' then 'van'
        when 'bicicleta' then 'bicicleta'
        else null
    end;
    select payload into v_settings from public.app_settings where id = 'system';
    if v_vehicle_key is null or v_settings is null then
        raise exception 'Veiculo ou configuracao de tarifa invalida';
    end if;

    if nullif(v_company, '') is null
        or not (coalesce(v_settings->'empresas', '[]'::jsonb) ? v_company) then
        raise exception 'Empresa nao cadastrada nas configuracoes';
    end if;

    v_expected_price := (v_settings->'valoresVeiculo'->>v_vehicle_key)::numeric;
    if (p_route->>'valorPacote')::numeric is distinct from v_expected_price
        or v_expected_price is null
        or v_expected_price < 0
        or p_route->>'veiculo' is distinct from v_driver->>'veiculo'
        or p_route->>'status' is distinct from 'Aberto'
        or coalesce((p_route->>'entregues')::numeric, 0) <> 0
        or coalesce((p_route->>'retornados')::numeric, 0) <> 0
        or coalesce((p_route->>'desconto')::numeric, 0) <> 0
        or p_route->>'pagamento' is distinct from 'Pendente' then
        raise exception 'Tarifa ou dados iniciais da saida invalidos';
    end if;

    perform pg_advisory_xact_lock(hashtextextended('rms-stock:' || v_route_date::text, 0));

    select coalesce(sum((payload->>'quantidade')::numeric), 0)
    into v_available
    from public.warehouse_entries
    where payload->>'data' = v_route_date::text
      and payload->>'empresa' = v_company;

    v_available := v_available - (
        select coalesce(sum((payload->>'saida')::numeric), 0)
        from public.routes
        where payload->>'data' = v_route_date::text
          and payload->>'empresa' = v_company
    );

    if v_quantity > v_available then
        raise exception 'Estoque insuficiente para %. Disponivel: % pacotes',
            v_company, greatest(v_available, 0);
    end if;

    insert into public.routes (id, payload)
    values (v_route_id, p_route);

    return p_route;
end;
$$;

CREATE OR REPLACE FUNCTION public.update_route(p_route_id text, p_changes jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
    v_old jsonb;
    v_new jsonb;
    v_before jsonb;
    v_closed boolean;
    v_old_date date;
    v_new_date date;
    v_driver_id text;
    v_company text;
    v_saida numeric;
    v_returned numeric := 0;
    v_discount numeric := 0;
    v_delivered numeric := 0;
    v_obs text;
    v_driver jsonb;
    v_settings jsonb;
    v_vehicle text;
    v_vehicle_key text;
    v_price numeric;
    v_entry_old jsonb;
    v_entry_new jsonb;
    v_removed text;
    v_pair record;
    v_key text;
    v_keys text[];
    v_before_map jsonb := '{}'::jsonb;
    v_balance numeric;
begin
    if public.current_app_role() is distinct from 'admin' then
        raise exception 'Somente administradores podem editar saidas';
    end if;
    if jsonb_typeof(p_changes) is distinct from 'object' then
        raise exception 'Dados da edicao invalidos';
    end if;

    select payload into v_old
    from public.routes
    where id = p_route_id
    for update;
    if v_old is null then
        raise exception 'Saida nao encontrada';
    end if;
    if v_old->>'pagamento' = 'Pago' then
        raise exception 'Saida ja paga. Desfaca o pagamento antes de editar';
    end if;

    v_closed := coalesce(v_old->>'status' = 'Fechado', false);
    v_old_date := (v_old->>'data')::date;

    v_new_date := (p_changes->>'data')::date;
    v_driver_id := p_changes->>'driverId';
    v_company := p_changes->>'empresa';
    v_saida := (p_changes->>'saida')::numeric;
    v_obs := left(coalesce(p_changes->>'observacao', ''), 200);

    if v_new_date is null
        or nullif(btrim(v_driver_id), '') is null
        or nullif(btrim(v_company), '') is null
        or v_saida is null or v_saida <= 0 or v_saida <> trunc(v_saida) then
        raise exception 'Dados da saida invalidos';
    end if;

    select payload into v_settings from public.app_settings where id = 'system';
    if v_settings is null then
        raise exception 'Configuracao de tarifa invalida';
    end if;

    v_vehicle := v_old->>'veiculo';
    v_price := (v_old->>'valorPacote')::numeric;
    if v_driver_id is distinct from (v_old->>'driverId') then
        select payload into v_driver from public.drivers where id = v_driver_id;
        if v_driver is null or v_driver->>'status' is distinct from 'Ativo' then
            raise exception 'Entregador nao encontrado ou inativo';
        end if;
        v_vehicle := v_driver->>'veiculo';
        v_vehicle_key := case lower(coalesce(v_vehicle, ''))
            when 'moto' then 'moto'
            when 'carro' then 'carro'
            when 'van' then 'van'
            when 'bicicleta' then 'bicicleta'
            else null
        end;
        v_price := (v_settings->'valoresVeiculo'->>v_vehicle_key)::numeric;
        if v_price is null or v_price < 0 then
            raise exception 'Veiculo ou tarifa invalida';
        end if;
    end if;

    if v_company is distinct from (v_old->>'empresa')
        and not (coalesce(v_settings->'empresas', '[]'::jsonb) ? v_company) then
        raise exception 'Empresa nao cadastrada nas configuracoes';
    end if;

    if v_closed then
        v_returned := coalesce((p_changes->>'retornados')::numeric, 0);
        v_discount := coalesce((p_changes->>'desconto')::numeric, 0);
        if v_returned < 0 or v_returned <> trunc(v_returned)
            or v_returned > v_saida or v_discount < 0 then
            raise exception 'Retorno ou desconto invalido';
        end if;
        v_delivered := v_saida - v_returned;
        if v_discount > v_delivered * v_price then
            raise exception 'Desconto maior que o valor da rota';
        end if;
    end if;

    -- Trava as datas envolvidas (em ordem, para evitar impasse entre edições).
    for v_pair in
        select distinct d
        from unnest(array[v_old_date, v_new_date, v_old_date + 1, v_new_date + 1]) as d
        order by d
    loop
        perform pg_advisory_xact_lock(hashtextextended('rms-stock:' || v_pair.d::text, 0));
    end loop;

    -- Saldos antes da edição, para as combinações (data, empresa) afetadas.
    v_keys := array[
        v_old_date::text || '|' || coalesce(v_old->>'empresa', ''),
        v_new_date::text || '|' || v_company,
        (v_old_date + 1)::text || '|' || coalesce(v_old->>'empresa', ''),
        (v_new_date + 1)::text || '|' || v_company
    ];
    foreach v_key in array v_keys loop
        v_before_map := v_before_map || jsonb_build_object(
            v_key,
            public.stock_balance(split_part(v_key, '|', 1),
                                 substr(v_key, position('|' in v_key) + 1))
        );
    end loop;

    v_new := v_old || jsonb_build_object(
        'data', v_new_date::text,
        'driverId', v_driver_id,
        'empresa', v_company,
        'veiculo', v_vehicle,
        'valorPacote', v_price,
        'saida', v_saida
    );
    if v_obs <> '' or v_old ? 'observacao' then
        v_new := v_new || jsonb_build_object('observacao', v_obs);
    end if;
    if v_closed then
        v_new := v_new || jsonb_build_object(
            'entregues', v_delivered,
            'retornados', v_returned,
            'desconto', v_discount
        );
    end if;

    select coalesce(jsonb_object_agg(k, v_old->k), '{}'::jsonb)
    into v_before
    from jsonb_object_keys(v_new) as k
    where (v_old->k) is distinct from (v_new->k);

    if v_before = '{}'::jsonb then
        return jsonb_build_object('route', v_old, 'warehouse_entry', null, 'removed_entry_id', null);
    end if;

    v_new := v_new || jsonb_build_object(
        'edicoes',
        coalesce(v_old->'edicoes', '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
            'em', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'),
            'por', coalesce(auth.jwt()->>'email', auth.uid()::text),
            'antes', v_before
        ))
    );

    -- Entrada automática de retorno (somente para saída fechada).
    if v_closed then
        select payload into v_entry_old
        from public.warehouse_entries
        where route_id = p_route_id and payload->>'origem' = 'retorno-rota'
        limit 1
        for update;

        if v_returned > 0 then
            select payload into v_driver from public.drivers where id = v_driver_id;
            v_entry_new := jsonb_build_object(
                'id', coalesce(v_entry_old->>'id', gen_random_uuid()::text),
                'data', (v_new_date + 1)::text,
                'quantidade', v_returned,
                'empresa', v_company,
                'observacao', 'Retorno automatico - '
                    || coalesce(v_driver->>'nome', 'Entregador') || ' - ' || v_company,
                'origem', 'retorno-rota',
                'routeId', p_route_id
            );
            if v_entry_old is null then
                insert into public.warehouse_entries (id, route_id, payload)
                values (v_entry_new->>'id', p_route_id, v_entry_new);
            else
                update public.warehouse_entries
                set payload = v_entry_new
                where id = v_entry_new->>'id';
            end if;
        elsif v_entry_old is not null then
            delete from public.warehouse_entries where id = v_entry_old->>'id';
            v_removed := v_entry_old->>'id';
        end if;
    end if;

    update public.routes
    set payload = v_new, updated_at = now()
    where id = p_route_id;

    -- O saldo não pode ficar negativo (nem piorar, se já estava negativo).
    foreach v_key in array v_keys loop
        v_balance := public.stock_balance(split_part(v_key, '|', 1),
                                          substr(v_key, position('|' in v_key) + 1));
        if v_balance < 0 and v_balance < (v_before_map->>v_key)::numeric then
            raise exception 'Alteracao nao permitida: o saldo de pacotes de % ficaria negativo em %',
                substr(v_key, position('|' in v_key) + 1),
                to_char(split_part(v_key, '|', 1)::date, 'DD/MM/YYYY');
        end if;
    end loop;

    return jsonb_build_object(
        'route', v_new,
        'warehouse_entry', v_entry_new,
        'removed_entry_id', v_removed
    );
end;
$$;

COMMIT;
