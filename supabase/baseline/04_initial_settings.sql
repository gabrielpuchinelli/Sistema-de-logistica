-- Configuração inicial genérica; nenhum dado comercial da RMSLogis.
-- O administrador deve cadastrar empresas e tarifas reais antes da operação.
BEGIN;
INSERT INTO public.app_settings (id, payload)
VALUES ('system', '{"empresa":"","operador":"","empresas":[],"valorPacote":0,"valoresVeiculo":{"moto":0,"carro":0,"van":0}}'::jsonb);
COMMIT;
