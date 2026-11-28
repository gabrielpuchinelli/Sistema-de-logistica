-- LoggiCore: estrutura public extraída em 2026-11-28.
-- Exclusivo para projeto Supabase NOVO e vazio; executar como postgres.
-- Não executar na RMSLogis nem em bancos com objetos do LoggiCore existentes.
BEGIN;
SET LOCAL check_function_bodies = false;
SET LOCAL search_path = '';

--
-- Name: admin_update_open_route_quantity(text, integer); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.admin_update_open_route_quantity(p_route_id text, p_quantity integer) RETURNS jsonb
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
declare
    v_route public.routes%rowtype;
    v_received numeric;
    v_dispatched numeric;
begin
    if public.current_app_role() is distinct from 'admin' then
        raise exception 'Somente administradores podem editar saidas abertas';
    end if;

    if p_quantity is null or p_quantity < 1 then
        raise exception 'A quantidade deve ser um numero inteiro maior que zero';
    end if;

    select * into v_route
    from public.routes
    where id = p_route_id
    for update;

    if not found or v_route.payload->>'status' is distinct from 'Aberto' then
        raise exception 'A saida nao existe ou nao esta aberta';
    end if;

    select coalesce(sum((payload->>'quantidade')::numeric), 0)
    into v_received
    from public.warehouse_entries
    where payload->>'data' = v_route.payload->>'data';

    select coalesce(sum((payload->>'saida')::numeric), 0)
    into v_dispatched
    from public.routes
    where payload->>'data' = v_route.payload->>'data'
      and id <> p_route_id;

    if p_quantity > v_received - v_dispatched then
        raise exception 'Estoque insuficiente. Disponivel para esta saida: % pacotes',
            greatest(0, v_received - v_dispatched);
    end if;

    update public.routes
    set payload = jsonb_set(payload, '{saida}', to_jsonb(p_quantity), false)
    where id = p_route_id
    returning * into v_route;

    return to_jsonb(v_route.payload);
end;
$$;


ALTER FUNCTION public.admin_update_open_route_quantity(p_route_id text, p_quantity integer) OWNER TO postgres;

--
-- Name: close_route(text, numeric, numeric); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.close_route(p_route_id text, p_returned numeric, p_discount numeric DEFAULT 0) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
    v_role text := public.current_app_role();
    v_route jsonb;
    v_entry jsonb;
    v_driver jsonb;
    v_route_date date;
    v_return_date date;
    v_delivered numeric;
    v_quantity numeric;
    v_unit_price numeric;
begin
    if coalesce(v_role, '') not in ('admin', 'operador') then
        raise exception 'Usuario sem permissao para fechar saidas';
    end if;
    if p_returned is null or p_discount is null
        or p_returned < 0 or p_returned <> trunc(p_returned)
        or p_discount < 0 then
        raise exception 'Retorno ou desconto invalido';
    end if;

    select payload into v_route
    from public.routes
    where id = p_route_id
    for update;
    if v_route is null or v_route->>'status' is distinct from 'Aberto' then
        raise exception 'A saida nao existe ou ja foi fechada';
    end if;

    v_quantity := (v_route->>'saida')::numeric;
    v_unit_price := (v_route->>'valorPacote')::numeric;
    if v_quantity is null or v_quantity <= 0 or v_quantity <> trunc(v_quantity)
        or v_unit_price is null or v_unit_price < 0 then
        raise exception 'Dados originais da saida invalidos';
    end if;
    if p_returned > v_quantity then
        raise exception 'Pacotes retornados nao podem superar a quantidade da saida';
    end if;
    v_delivered := v_quantity - p_returned;
    if p_discount > v_delivered * v_unit_price then
        raise exception 'Desconto maior que o valor da rota';
    end if;

    v_route_date := (v_route->>'data')::date;
    v_return_date := v_route_date + 1;
    if p_returned > 0 then
        perform pg_advisory_xact_lock(hashtextextended('rms-stock:' || v_return_date::text, 0));
    end if;

    v_route := v_route || jsonb_build_object(
        'entregues', v_delivered,
        'retornados', p_returned,
        'desconto', p_discount,
        'status', 'Fechado',
        'pagamento', 'Pendente'
    );
    update public.routes
    set payload = v_route, updated_at = now()
    where id = p_route_id;

    if p_returned > 0 then
        select payload into v_driver
        from public.drivers
        where id = v_route->>'driverId';

        v_entry := jsonb_build_object(
            'id', gen_random_uuid()::text,
            'data', v_return_date::text,
            'quantidade', p_returned,
            'empresa', v_route->>'empresa',
            'observacao', 'Retorno automatico - '
                || coalesce(v_driver->>'nome', 'Entregador') || ' - '
                || coalesce(v_route->>'empresa', 'Empresa nao informada'),
            'origem', 'retorno-rota',
            'routeId', p_route_id
        );
        insert into public.warehouse_entries (id, route_id, payload)
        values (v_entry->>'id', p_route_id, v_entry);
    end if;

    return jsonb_build_object('route', v_route, 'warehouse_entry', v_entry);
end;
$$;


ALTER FUNCTION public.close_route(p_route_id text, p_returned numeric, p_discount numeric) OWNER TO postgres;

--
-- Name: create_profile_for_user(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.create_profile_for_user() RETURNS trigger
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
begin
    insert into public.profiles (id, role) values (new.id, 'operador');
    return new;
end;
$$;


ALTER FUNCTION public.create_profile_for_user() OWNER TO postgres;

--
-- Name: create_route(jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.create_route(p_route jsonb) RETURNS jsonb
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


ALTER FUNCTION public.create_route(p_route jsonb) OWNER TO postgres;

--
-- Name: current_app_role(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.current_app_role() RETURNS text
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
    select role from public.profiles where id = (select auth.uid())
$$;


ALTER FUNCTION public.current_app_role() OWNER TO postgres;

--
-- Name: delete_warehouse_entry(text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.delete_warehouse_entry(p_entry_id text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
    v_old jsonb;
    v_route_id text;
    v_date date;
    v_company text;
    v_before numeric;
    v_after numeric;
begin
    if public.current_app_role() is distinct from 'admin' then
        raise exception 'Somente administradores podem excluir entradas';
    end if;

    select payload, route_id into v_old, v_route_id
    from public.warehouse_entries
    where id = p_entry_id
    for update;
    if v_old is null then
        raise exception 'Entrada nao encontrada';
    end if;
    if v_route_id is not null or v_old ? 'routeId' or v_old->>'origem' is not null then
        raise exception 'Retornos de rota nao podem ser excluidos aqui. Edite a saida no Historico';
    end if;

    v_date := (v_old->>'data')::date;
    v_company := coalesce(v_old->>'empresa', '');
    perform pg_advisory_xact_lock(hashtextextended('rms-stock:' || v_date::text, 0));

    v_before := public.stock_balance(v_date::text, v_company);
    delete from public.warehouse_entries where id = p_entry_id;
    v_after := public.stock_balance(v_date::text, v_company);

    if v_after < 0 and v_after < v_before then
        raise exception 'Exclusao nao permitida: o saldo de pacotes de % ficaria negativo em %',
            v_company, to_char(v_date, 'DD/MM/YYYY');
    end if;

    insert into public.audit_log (actor, action, target, details)
    values (coalesce(auth.jwt()->>'email', auth.uid()::text),
            'excluir_entrada_pacotes', p_entry_id,
            jsonb_build_object('antes', v_old));

    return jsonb_build_object('removed_entry_id', p_entry_id);
end;
$$;


ALTER FUNCTION public.delete_warehouse_entry(p_entry_id text) OWNER TO postgres;

--
-- Name: get_driver_details(text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.get_driver_details(p_driver_id text) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
    v_role text;
    v_driver jsonb;
begin
    select role into v_role from public.profiles where id = auth.uid();
    if coalesce(v_role, '') not in ('admin', 'operador') then
        raise exception 'Acesso negado';
    end if;

    select d.payload || coalesce(dp.payload, '{}'::jsonb)
    into v_driver
    from public.drivers d
    left join public.driver_private dp on dp.id = d.id
    where d.id = p_driver_id;

    if v_driver is null then
        raise exception 'Entregador nao encontrado';
    end if;
    return v_driver;
end;
$$;


ALTER FUNCTION public.get_driver_details(p_driver_id text) OWNER TO postgres;

--
-- Name: register_driver(jsonb, jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.register_driver(p_driver jsonb, p_private jsonb) RETURNS jsonb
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
        or coalesce(p_driver->>'veiculo', '') not in ('Moto', 'Carro', 'Van')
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


ALTER FUNCTION public.register_driver(p_driver jsonb, p_private jsonb) OWNER TO postgres;

--
-- Name: register_warehouse_entry(jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.register_warehouse_entry(p_entry jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
    v_entry jsonb;
    v_entry_date date;
    v_quantity numeric;
    v_company text := p_entry->>'empresa';
    v_settings jsonb;
begin
    if coalesce(public.current_app_role(), '') not in ('admin', 'operador') then
        raise exception 'Usuario sem permissao para registrar entradas';
    end if;
    if jsonb_typeof(p_entry) <> 'object'
        or p_entry->>'data' is null
        or p_entry ? 'routeId'
        or p_entry ? 'origem' then
        raise exception 'Dados invalidos para entrada manual';
    end if;

    select payload into v_settings from public.app_settings where id = 'system';
    if nullif(v_company, '') is null
        or v_settings is null
        or not (coalesce(v_settings->'empresas', '[]'::jsonb) ? v_company) then
        raise exception 'Empresa nao cadastrada nas configuracoes';
    end if;

    v_entry_date := (p_entry->>'data')::date;
    v_quantity := (p_entry->>'quantidade')::numeric;
    if v_quantity is null or v_quantity <= 0 or v_quantity <> trunc(v_quantity) then
        raise exception 'A quantidade deve ser um inteiro maior que zero';
    end if;

    perform pg_advisory_xact_lock(hashtextextended('rms-stock:' || v_entry_date::text, 0));

    v_entry := p_entry || jsonb_build_object(
        'id', coalesce(p_entry->>'id', gen_random_uuid()::text)
    );
    insert into public.warehouse_entries (id, route_id, payload)
    values (v_entry->>'id', null, v_entry);

    return v_entry;
end;
$$;


ALTER FUNCTION public.register_warehouse_entry(p_entry jsonb) OWNER TO postgres;

--
-- Name: stock_balance(text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.stock_balance(p_date text, p_company text) RETURNS numeric
    LANGUAGE sql STABLE SECURITY DEFINER
    SET search_path TO ''
    AS $$
    select coalesce((select sum((payload->>'quantidade')::numeric)
                     from public.warehouse_entries
                     where payload->>'data' = p_date
                       and payload->>'empresa' = p_company), 0)
         - coalesce((select sum((payload->>'saida')::numeric)
                     from public.routes
                     where payload->>'data' = p_date
                       and payload->>'empresa' = p_company), 0)
$$;


ALTER FUNCTION public.stock_balance(p_date text, p_company text) OWNER TO postgres;

--
-- Name: update_driver(jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.update_driver(p_driver jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
    v_role text;
    v_id text;
    v_public jsonb;
    v_private jsonb;
begin
    select role into v_role from public.profiles where id = auth.uid();
    if coalesce(v_role, '') not in ('admin', 'operador') then
        raise exception 'Acesso negado';
    end if;

    v_id := p_driver->>'id';
    if v_id is null then
        raise exception 'Identificador do entregador obrigatorio';
    end if;

    v_public := p_driver - array['cpf', 'cnh', 'endereco', 'email', 'pixTipo', 'pixChave', 'docIdentidade', 'docResidencia'];
    v_private := jsonb_build_object(
        'cpf', coalesce(p_driver->>'cpf', ''),
        'cnh', coalesce(p_driver->>'cnh', ''),
        'endereco', coalesce(p_driver->>'endereco', ''),
        'email', coalesce(p_driver->>'email', ''),
        'pixTipo', coalesce(p_driver->>'pixTipo', ''),
        'pixChave', coalesce(p_driver->>'pixChave', ''),
        'docIdentidade', coalesce(p_driver->>'docIdentidade', ''),
        'docResidencia', coalesce(p_driver->>'docResidencia', '')
    );

    update public.drivers set payload = v_public where id = v_id;
    if not found then
        raise exception 'Entregador nao encontrado';
    end if;
    update public.driver_private set payload = v_private where id = v_id;
    if not found then
        insert into public.driver_private (id, payload) values (v_id, v_private);
    end if;

    return v_public || v_private;
end;
$$;


ALTER FUNCTION public.update_driver(p_driver jsonb) OWNER TO postgres;

--
-- Name: update_driver_pix(text, text, text); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.update_driver_pix(p_driver_id text, p_pix_tipo text, p_pix_chave text) RETURNS void
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO 'public'
    AS $$
declare
    v_role text;
begin
    select role into v_role
    from public.profiles
    where id = auth.uid();

    if coalesce(v_role, '') not in ('admin', 'operador') then
        raise exception 'Acesso negado';
    end if;

    if coalesce(p_pix_chave, '') <> '' and p_pix_tipo not in ('cpf', 'cnpj', 'email', 'telefone', 'aleatoria') then
        raise exception 'Tipo de chave Pix inválido';
    end if;

    update public.driver_private
    set payload = payload || jsonb_build_object(
        'pixTipo', coalesce(p_pix_tipo, ''),
        'pixChave', coalesce(p_pix_chave, '')
    )
    where id = p_driver_id;

    if not found then
        raise exception 'Cadastro privado do entregador não encontrado';
    end if;
end;
$$;


ALTER FUNCTION public.update_driver_pix(p_driver_id text, p_pix_tipo text, p_pix_chave text) OWNER TO postgres;

--
-- Name: update_route(text, jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.update_route(p_route_id text, p_changes jsonb) RETURNS jsonb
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


ALTER FUNCTION public.update_route(p_route_id text, p_changes jsonb) OWNER TO postgres;

--
-- Name: update_warehouse_entry(text, jsonb); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.update_warehouse_entry(p_entry_id text, p_changes jsonb) RETURNS jsonb
    LANGUAGE plpgsql SECURITY DEFINER
    SET search_path TO ''
    AS $$
declare
    v_old jsonb;
    v_new jsonb;
    v_route_id text;
    v_old_date date;
    v_old_company text;
    v_date date;
    v_company text;
    v_qty numeric;
    v_settings jsonb;
    v_pair record;
    v_key text;
    v_keys text[];
    v_before_map jsonb := '{}'::jsonb;
    v_balance numeric;
begin
    if public.current_app_role() is distinct from 'admin' then
        raise exception 'Somente administradores podem editar entradas';
    end if;
    if jsonb_typeof(p_changes) is distinct from 'object' then
        raise exception 'Dados da edicao invalidos';
    end if;

    select payload, route_id into v_old, v_route_id
    from public.warehouse_entries
    where id = p_entry_id
    for update;
    if v_old is null then
        raise exception 'Entrada nao encontrada';
    end if;
    if v_route_id is not null or v_old ? 'routeId' or v_old->>'origem' is not null then
        raise exception 'Retornos de rota nao podem ser editados aqui. Edite a saida no Historico';
    end if;

    v_old_date := (v_old->>'data')::date;
    v_old_company := coalesce(v_old->>'empresa', '');
    v_date := (p_changes->>'data')::date;
    v_company := p_changes->>'empresa';
    v_qty := (p_changes->>'quantidade')::numeric;

    if v_date is null
        or nullif(btrim(v_company), '') is null
        or v_qty is null or v_qty <= 0 or v_qty <> trunc(v_qty) then
        raise exception 'Dados da entrada invalidos';
    end if;

    select payload into v_settings from public.app_settings where id = 'system';
    if v_company is distinct from v_old_company
        and not (coalesce(v_settings->'empresas', '[]'::jsonb) ? v_company) then
        raise exception 'Empresa nao cadastrada nas configuracoes';
    end if;

    for v_pair in
        select distinct d
        from unnest(array[v_old_date, v_date]) as d
        order by d
    loop
        perform pg_advisory_xact_lock(hashtextextended('rms-stock:' || v_pair.d::text, 0));
    end loop;

    v_keys := array[
        v_old_date::text || '|' || v_old_company,
        v_date::text || '|' || v_company
    ];
    foreach v_key in array v_keys loop
        v_before_map := v_before_map || jsonb_build_object(
            v_key,
            public.stock_balance(split_part(v_key, '|', 1),
                                 substr(v_key, position('|' in v_key) + 1))
        );
    end loop;

    v_new := v_old || jsonb_build_object(
        'data', v_date::text,
        'empresa', v_company,
        'quantidade', v_qty
    );
    if v_new = v_old then
        return jsonb_build_object('entry', v_old);
    end if;

    update public.warehouse_entries
    set payload = v_new
    where id = p_entry_id;

    foreach v_key in array v_keys loop
        v_balance := public.stock_balance(split_part(v_key, '|', 1),
                                          substr(v_key, position('|' in v_key) + 1));
        if v_balance < 0 and v_balance < (v_before_map->>v_key)::numeric then
            raise exception 'Alteracao nao permitida: o saldo de pacotes de % ficaria negativo em %',
                substr(v_key, position('|' in v_key) + 1),
                to_char(split_part(v_key, '|', 1)::date, 'DD/MM/YYYY');
        end if;
    end loop;

    insert into public.audit_log (actor, action, target, details)
    values (coalesce(auth.jwt()->>'email', auth.uid()::text),
            'editar_entrada_pacotes', p_entry_id,
            jsonb_build_object('antes', v_old, 'depois', v_new));

    return jsonb_build_object('entry', v_new);
end;
$$;


ALTER FUNCTION public.update_warehouse_entry(p_entry_id text, p_changes jsonb) OWNER TO postgres;

--
-- Name: validate_operator_route(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.validate_operator_route() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
begin
    if public.current_app_role() <> 'operador' then
        return new;
    end if;

    if tg_op = 'INSERT' then
        if new.payload->>'status' is distinct from 'Aberto'
            or coalesce((new.payload->>'entregues')::numeric, 0) <> 0
            or coalesce((new.payload->>'retornados')::numeric, 0) <> 0
            or coalesce((new.payload->>'desconto')::numeric, 0) <> 0
            or new.payload->>'pagamento' is distinct from 'Pendente' then
            raise exception 'Operadores so podem registrar novas rotas em aberto';
        end if;
        return new;
    end if;

    if (new.payload - array['status', 'entregues', 'retornados', 'desconto'])
        is distinct from (old.payload - array['status', 'entregues', 'retornados', 'desconto'])
        or old.payload->>'status' is distinct from 'Aberto'
        or new.payload->>'status' is distinct from 'Fechado'
        or coalesce((new.payload->>'entregues')::numeric, 0) < 0
        or coalesce((new.payload->>'retornados')::numeric, 0) < 0
        or coalesce((new.payload->>'desconto')::numeric, 0) < 0
        or coalesce((new.payload->>'entregues')::numeric, 0)
            + coalesce((new.payload->>'retornados')::numeric, 0)
            <> coalesce((old.payload->>'saida')::numeric, 0)
        or coalesce((new.payload->>'desconto')::numeric, 0)
            > coalesce((new.payload->>'entregues')::numeric, 0)
                * coalesce((old.payload->>'valorPacote')::numeric, 0) then
        raise exception 'Operadores so podem fechar rotas abertas com quantidades validas';
    end if;
    return new;
end;
$$;


ALTER FUNCTION public.validate_operator_route() OWNER TO postgres;

--
-- Name: validate_operator_warehouse_entry(); Type: FUNCTION; Schema: public; Owner: postgres
--

CREATE FUNCTION public.validate_operator_warehouse_entry() RETURNS trigger
    LANGUAGE plpgsql
    SET search_path TO ''
    AS $$
declare
    route_payload jsonb;
begin
    if coalesce(public.current_app_role(), '') <> 'operador' then
        return new;
    end if;

    if tg_op <> 'INSERT' then
        raise exception 'Operadores so podem registrar novas entradas';
    end if;

    -- Entrada manual (sem origem): nao pode estar ligada a uma rota.
    if new.payload->>'origem' is null then
        if new.route_id is not null or new.payload ? 'routeId' then
            raise exception 'Entrada manual invalida';
        end if;
        return new;
    end if;

    if new.payload->>'origem' <> 'retorno-rota' then
        raise exception 'Origem de entrada invalida para operador';
    end if;

    select payload into route_payload from public.routes where id = new.payload->>'routeId';
    if route_payload is null
        or route_payload->>'status' is distinct from 'Fechado'
        or coalesce((route_payload->>'retornados')::numeric, 0)
            <> coalesce((new.payload->>'quantidade')::numeric, 0)
        or ((route_payload->>'data')::date + 1) <> (new.payload->>'data')::date
        or (route_payload->>'empresa') is distinct from (new.payload->>'empresa') then
        raise exception 'Entrada de retorno nao corresponde a uma rota fechada';
    end if;
    return new;
end;
$$;


ALTER FUNCTION public.validate_operator_warehouse_entry() OWNER TO postgres;

SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: app_settings; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.app_settings (
    id text NOT NULL,
    payload jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT app_settings_id_check CHECK ((id = 'system'::text))
);


ALTER TABLE public.app_settings OWNER TO postgres;

--
-- Name: audit_log; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.audit_log (
    id bigint NOT NULL,
    at timestamp with time zone DEFAULT now() NOT NULL,
    actor text,
    action text NOT NULL,
    target text,
    details jsonb
);


ALTER TABLE public.audit_log OWNER TO postgres;

--
-- Name: audit_log_id_seq; Type: SEQUENCE; Schema: public; Owner: postgres
--

ALTER TABLE public.audit_log ALTER COLUMN id ADD GENERATED ALWAYS AS IDENTITY (
    SEQUENCE NAME public.audit_log_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1
);


--
-- Name: driver_private; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.driver_private (
    id text NOT NULL,
    payload jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.driver_private OWNER TO postgres;

--
-- Name: drivers; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.drivers (
    id text NOT NULL,
    payload jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.drivers OWNER TO postgres;

--
-- Name: employees; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.employees (
    id text NOT NULL,
    payload jsonb NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.employees OWNER TO postgres;

--
-- Name: profiles; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.profiles (
    id uuid NOT NULL,
    role text DEFAULT 'operador'::text NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT profiles_role_check CHECK ((role = ANY (ARRAY['admin'::text, 'operador'::text])))
);


ALTER TABLE public.profiles OWNER TO postgres;

--
-- Name: receipts; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.receipts (
    id text NOT NULL,
    payload jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.receipts OWNER TO postgres;

--
-- Name: routes; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.routes (
    id text NOT NULL,
    payload jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.routes OWNER TO postgres;

--
-- Name: warehouse_entries; Type: TABLE; Schema: public; Owner: postgres
--

CREATE TABLE public.warehouse_entries (
    id text NOT NULL,
    route_id text,
    payload jsonb NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL
);


ALTER TABLE public.warehouse_entries OWNER TO postgres;

--
-- Name: app_settings app_settings_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.app_settings
    ADD CONSTRAINT app_settings_pkey PRIMARY KEY (id);


--
-- Name: audit_log audit_log_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.audit_log
    ADD CONSTRAINT audit_log_pkey PRIMARY KEY (id);


--
-- Name: driver_private driver_private_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.driver_private
    ADD CONSTRAINT driver_private_pkey PRIMARY KEY (id);


--
-- Name: drivers drivers_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_pkey PRIMARY KEY (id);


--
-- Name: employees employees_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.employees
    ADD CONSTRAINT employees_pkey PRIMARY KEY (id);


--
-- Name: profiles profiles_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);


--
-- Name: receipts receipts_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.receipts
    ADD CONSTRAINT receipts_pkey PRIMARY KEY (id);


--
-- Name: routes routes_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.routes
    ADD CONSTRAINT routes_pkey PRIMARY KEY (id);


--
-- Name: warehouse_entries warehouse_entries_pkey; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.warehouse_entries
    ADD CONSTRAINT warehouse_entries_pkey PRIMARY KEY (id);


--
-- Name: warehouse_entries warehouse_entries_route_id_key; Type: CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.warehouse_entries
    ADD CONSTRAINT warehouse_entries_route_id_key UNIQUE (route_id);


--
-- Name: routes validate_operator_route; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER validate_operator_route BEFORE INSERT OR UPDATE ON public.routes FOR EACH ROW EXECUTE FUNCTION public.validate_operator_route();


--
-- Name: warehouse_entries validate_operator_warehouse_entry; Type: TRIGGER; Schema: public; Owner: postgres
--

CREATE TRIGGER validate_operator_warehouse_entry BEFORE INSERT OR UPDATE ON public.warehouse_entries FOR EACH ROW EXECUTE FUNCTION public.validate_operator_warehouse_entry();


--
-- Name: driver_private driver_private_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.driver_private
    ADD CONSTRAINT driver_private_id_fkey FOREIGN KEY (id) REFERENCES public.drivers(id) ON DELETE CASCADE;


--
-- Name: profiles profiles_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;


--
-- Name: warehouse_entries warehouse_entries_route_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: postgres
--

ALTER TABLE ONLY public.warehouse_entries
    ADD CONSTRAINT warehouse_entries_route_id_fkey FOREIGN KEY (route_id) REFERENCES public.routes(id) ON DELETE CASCADE;


--
-- Name: drivers Admins can delete drivers; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can delete drivers" ON public.drivers FOR DELETE TO authenticated USING ((public.current_app_role() = 'admin'::text));


--
-- Name: driver_private Admins can delete private driver data; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can delete private driver data" ON public.driver_private FOR DELETE TO authenticated USING ((public.current_app_role() = 'admin'::text));


--
-- Name: receipts Admins can delete receipts; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can delete receipts" ON public.receipts FOR DELETE TO authenticated USING ((public.current_app_role() = 'admin'::text));


--
-- Name: routes Admins can delete routes; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can delete routes" ON public.routes FOR DELETE TO authenticated USING ((public.current_app_role() = 'admin'::text));


--
-- Name: warehouse_entries Admins can delete warehouse_entries; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can delete warehouse_entries" ON public.warehouse_entries FOR DELETE TO authenticated USING ((public.current_app_role() = 'admin'::text));


--
-- Name: driver_private Admins can insert private driver data; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can insert private driver data" ON public.driver_private FOR INSERT TO authenticated WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: app_settings Admins can insert settings; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can insert settings" ON public.app_settings FOR INSERT TO authenticated WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: driver_private Admins can read private driver data; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can read private driver data" ON public.driver_private FOR SELECT TO authenticated USING ((public.current_app_role() = 'admin'::text));


--
-- Name: driver_private Admins can update private driver data; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can update private driver data" ON public.driver_private FOR UPDATE TO authenticated USING ((public.current_app_role() = 'admin'::text)) WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: app_settings Admins can update settings; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Admins can update settings" ON public.app_settings FOR UPDATE TO authenticated USING ((public.current_app_role() = 'admin'::text)) WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: drivers Authenticated users can insert drivers; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can insert drivers" ON public.drivers FOR INSERT TO authenticated WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: receipts Authenticated users can insert receipts; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can insert receipts" ON public.receipts FOR INSERT TO authenticated WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: routes Authenticated users can insert routes; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can insert routes" ON public.routes FOR INSERT TO authenticated WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: warehouse_entries Authenticated users can insert warehouse_entries; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can insert warehouse_entries" ON public.warehouse_entries FOR INSERT TO authenticated WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: drivers Authenticated users can read drivers; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can read drivers" ON public.drivers FOR SELECT TO authenticated USING ((public.current_app_role() = ANY (ARRAY['admin'::text, 'operador'::text])));


--
-- Name: receipts Authenticated users can read receipts; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can read receipts" ON public.receipts FOR SELECT TO authenticated USING ((public.current_app_role() = 'admin'::text));


--
-- Name: routes Authenticated users can read routes; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can read routes" ON public.routes FOR SELECT TO authenticated USING ((public.current_app_role() = ANY (ARRAY['admin'::text, 'operador'::text])));


--
-- Name: app_settings Authenticated users can read settings; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can read settings" ON public.app_settings FOR SELECT TO authenticated USING ((public.current_app_role() = ANY (ARRAY['admin'::text, 'operador'::text])));


--
-- Name: warehouse_entries Authenticated users can read warehouse_entries; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can read warehouse_entries" ON public.warehouse_entries FOR SELECT TO authenticated USING ((public.current_app_role() = ANY (ARRAY['admin'::text, 'operador'::text])));


--
-- Name: drivers Authenticated users can update drivers; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can update drivers" ON public.drivers FOR UPDATE TO authenticated USING ((public.current_app_role() = 'admin'::text)) WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: receipts Authenticated users can update receipts; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can update receipts" ON public.receipts FOR UPDATE TO authenticated USING ((public.current_app_role() = 'admin'::text)) WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: routes Authenticated users can update routes; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can update routes" ON public.routes FOR UPDATE TO authenticated USING ((public.current_app_role() = 'admin'::text)) WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: warehouse_entries Authenticated users can update warehouse_entries; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Authenticated users can update warehouse_entries" ON public.warehouse_entries FOR UPDATE TO authenticated USING ((public.current_app_role() = 'admin'::text)) WITH CHECK ((public.current_app_role() = 'admin'::text));


--
-- Name: profiles Users can read their own profile; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY "Users can read their own profile" ON public.profiles FOR SELECT TO authenticated USING ((id = ( SELECT auth.uid() AS uid)));


--
-- Name: app_settings; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.app_settings ENABLE ROW LEVEL SECURITY;

--
-- Name: audit_log; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;

--
-- Name: audit_log audit_log_select; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY audit_log_select ON public.audit_log FOR SELECT TO authenticated USING ((COALESCE(public.current_app_role(), ''::text) = 'admin'::text));


--
-- Name: driver_private; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.driver_private ENABLE ROW LEVEL SECURITY;

--
-- Name: drivers; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.drivers ENABLE ROW LEVEL SECURITY;

--
-- Name: employees; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.employees ENABLE ROW LEVEL SECURITY;

--
-- Name: employees employees_delete; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY employees_delete ON public.employees FOR DELETE TO authenticated USING ((COALESCE(public.current_app_role(), ''::text) = 'admin'::text));


--
-- Name: employees employees_insert; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY employees_insert ON public.employees FOR INSERT TO authenticated WITH CHECK ((COALESCE(public.current_app_role(), ''::text) = 'admin'::text));


--
-- Name: employees employees_select; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY employees_select ON public.employees FOR SELECT TO authenticated USING ((COALESCE(public.current_app_role(), ''::text) = 'admin'::text));


--
-- Name: employees employees_update; Type: POLICY; Schema: public; Owner: postgres
--

CREATE POLICY employees_update ON public.employees FOR UPDATE TO authenticated USING ((COALESCE(public.current_app_role(), ''::text) = 'admin'::text)) WITH CHECK ((COALESCE(public.current_app_role(), ''::text) = 'admin'::text));


--
-- Name: profiles; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;

--
-- Name: receipts; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.receipts ENABLE ROW LEVEL SECURITY;

--
-- Name: routes; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.routes ENABLE ROW LEVEL SECURITY;

--
-- Name: warehouse_entries; Type: ROW SECURITY; Schema: public; Owner: postgres
--

ALTER TABLE public.warehouse_entries ENABLE ROW LEVEL SECURITY;

-- Permissões explícitas dos objetos do LoggiCore. Não altera privilégios padrão globais.
GRANT USAGE ON SCHEMA public TO authenticated, service_role;

REVOKE ALL PRIVILEGES ON TABLE public.app_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.app_settings TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.app_settings TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.audit_log FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.audit_log TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.audit_log TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.driver_private FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.driver_private TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.driver_private TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.drivers FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.drivers TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.drivers TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.employees FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.employees TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.employees TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.profiles TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.profiles TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.receipts FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.receipts TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.receipts TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.routes FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.routes TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.routes TO service_role;

REVOKE ALL PRIVILEGES ON TABLE public.warehouse_entries FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.warehouse_entries TO authenticated;
GRANT ALL PRIVILEGES ON TABLE public.warehouse_entries TO service_role;

REVOKE ALL PRIVILEGES ON SEQUENCE public.audit_log_id_seq FROM PUBLIC, anon, authenticated;
GRANT ALL PRIVILEGES ON SEQUENCE public.audit_log_id_seq TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.admin_update_open_route_quantity(text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_update_open_route_quantity(text, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.admin_update_open_route_quantity(text, integer) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.close_route(text, numeric, numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.close_route(text, numeric, numeric) TO service_role;
GRANT EXECUTE ON FUNCTION public.close_route(text, numeric, numeric) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.create_profile_for_user() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_profile_for_user() TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.create_route(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.create_route(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.create_route(jsonb) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.current_app_role() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.current_app_role() TO service_role;
GRANT EXECUTE ON FUNCTION public.current_app_role() TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.delete_warehouse_entry(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.delete_warehouse_entry(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.delete_warehouse_entry(text) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.get_driver_details(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_driver_details(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_driver_details(text) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.register_driver(jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.register_driver(jsonb, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.register_driver(jsonb, jsonb) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.register_warehouse_entry(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.register_warehouse_entry(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.register_warehouse_entry(jsonb) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.stock_balance(text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.stock_balance(text, text) TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.update_driver(jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_driver(jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_driver(jsonb) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.update_driver_pix(text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_driver_pix(text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_driver_pix(text, text, text) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.update_route(text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_route(text, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_route(text, jsonb) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.update_warehouse_entry(text, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.update_warehouse_entry(text, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.update_warehouse_entry(text, jsonb) TO authenticated;

REVOKE ALL PRIVILEGES ON FUNCTION public.validate_operator_route() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.validate_operator_route() TO service_role;

REVOKE ALL PRIVILEGES ON FUNCTION public.validate_operator_warehouse_entry() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.validate_operator_warehouse_entry() TO service_role;

COMMIT;
