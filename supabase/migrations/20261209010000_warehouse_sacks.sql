-- Caslu Log: chegadas permanecem separadas do estoque até a conferência.
begin;

create table public.warehouse_sack_arrivals (
    id uuid primary key,
    dia date not null,
    empresa text not null,
    sacas integer not null check (sacas > 0),
    chegada_em timestamptz not null default now(),
    conferida_em timestamptz,
    entrada_id text references public.warehouse_entries(id) on delete set null
);
create index warehouse_sack_day_company on public.warehouse_sack_arrivals (dia, empresa);
alter table public.warehouse_sack_arrivals enable row level security;
revoke all on public.warehouse_sack_arrivals from public, anon, authenticated;
grant select, delete on public.warehouse_sack_arrivals to authenticated;
create policy sack_arrivals_read on public.warehouse_sack_arrivals for select to authenticated
using (public.current_app_role() in ('admin','operador'));

create policy sack_arrivals_admin_delete on public.warehouse_sack_arrivals for delete to authenticated
using (public.current_app_role() = 'admin');

create function public.save_sack_arrival(p_id uuid, p_dia date, p_empresa text, p_sacas integer, p_anterior integer)
returns void language plpgsql security definer set search_path = '' as $$
begin
    if coalesce(public.current_app_role(),'') not in ('admin','operador') then
        raise exception 'Acesso negado' using errcode = '42501';
    end if;
    if p_dia is null or p_dia > (now() at time zone 'America/Sao_Paulo')::date
        or p_sacas is null or p_sacas <= 0 then
        raise exception 'Informe uma data válida e uma quantidade positiva.';
    end if;
    perform pg_advisory_xact_lock(hashtextextended('sacas:' || (p_dia - date '2000-01-01')::text || ':' || p_empresa, 0));
    if p_anterior is null then
        if not exists (select 1 from public.app_settings where id='system'
            and (payload->'empresas') ? p_empresa) then
            raise exception 'Empresa não cadastrada.';
        end if;
        insert into public.warehouse_sack_arrivals(id, dia, empresa, sacas)
        values (p_id, p_dia, p_empresa, p_sacas) on conflict(id) do nothing;
        if not found and not exists (select 1 from public.warehouse_sack_arrivals
            where id=p_id and dia=p_dia and empresa=p_empresa and sacas=p_sacas) then
            raise exception 'Chegada já registrada com outros dados.';
        end if;
    else
        update public.warehouse_sack_arrivals set sacas=p_sacas
        where id=p_id and dia=p_dia and empresa=p_empresa and conferida_em is null and sacas=p_anterior;
        if not found then raise exception 'A chegada mudou. Atualize a lista.'; end if;
    end if;
end;
$$;

create function public.confirm_sack_arrivals(p_dia date, p_empresa text, p_pendentes jsonb, p_pacotes integer)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
    v_pendentes jsonb;
    v_total bigint;
    v_entrada jsonb;
begin
    if coalesce(public.current_app_role(),'') not in ('admin','operador') then
        raise exception 'Acesso negado' using errcode = '42501';
    end if;
    if p_pacotes is null or p_pacotes <= 0 then raise exception 'Informe o total de pacotes.'; end if;
    -- Serializa chegada, correção e conferência para esta empresa neste dia.
    perform pg_advisory_xact_lock(hashtextextended('sacas:' || (p_dia - date '2000-01-01')::text || ':' || p_empresa, 0));
    select jsonb_object_agg(id::text,sacas), sum(sacas) into v_pendentes,v_total
    from public.warehouse_sack_arrivals where dia=p_dia and empresa=p_empresa and conferida_em is null;
    if v_pendentes is null or v_pendentes is distinct from p_pendentes then
        raise exception 'As chegadas pendentes mudaram. Confira a lista atualizada.';
    end if;
    v_entrada := public.register_warehouse_entry(jsonb_build_object(
        'data',p_dia,'empresa',p_empresa,'quantidade',p_pacotes,
        'observacao',format('Conferência de %s sacas',v_total)));
    update public.warehouse_sack_arrivals set entrada_id=v_entrada->>'id', conferida_em=clock_timestamp()
    where dia=p_dia and empresa=p_empresa and conferida_em is null;
    return v_entrada;
end;
$$;
revoke all on function public.save_sack_arrival(uuid,date,text,integer,integer), public.confirm_sack_arrivals(date,text,jsonb,integer) from public,anon,authenticated;
grant execute on function public.save_sack_arrival(uuid,date,text,integer,integer), public.confirm_sack_arrivals(date,text,jsonb,integer) to authenticated;
commit;
