# Baseline LoggiCore — instalação inicial

Estado: candidato para validação em um projeto Supabase novo. Não executar em produção existente.

## Ordem de instalação manual

1. Criar projeto Supabase vazio; conferir que `auth.users`, `storage.buckets` e `storage.objects` existem e que a versão de PostgreSQL é compatível (origem: 17.11). Conferir as extensões disponíveis, sem recriar extensões gerenciadas.
2. Desativar cadastro público e login anônimo, habilitar provedor de e-mail e manter confirmação de e-mail.
3. Executar `01_public_schema.sql` como postgres.
4. Executar `02_auth.sql` antes de criar usuários.
5. Executar `03_storage.sql`.
6. Executar uma única vez a migration já existente `../migrations/20261119000000_add_employee_docs.sql` (não é duplicada neste baseline). Verificar se não há outras migrations aplicáveis no repositório.
7. Executar `04_initial_settings.sql`.
8. Criar os usuários pelo painel Auth, conferir seus perfis e promover explicitamente somente o administrador autorizado por SQL, pelo UUID do usuário correto.
9. Validar as tabelas, as funções, as políticas, os buckets privados e os fluxos de admin e operador, incluindo chamadas sem autenticação e permissões de Storage. Testar com dados fictícios. Configurar empresas e tarifas antes de uso real.

## Alterações em relação ao dump

- Mantidos os corpos das 16 funções, as nove tabelas, constraints, os dois triggers de public e as 29 políticas RLS.
- Removidos comandos psql do dump, criação/alteração do schema public já gerenciado e alterações globais de privilégios padrão.
- Privilégios dos objetos da aplicação explicitamente limitados: anon e PUBLIC sem acesso direto; authenticated recebe apenas operações necessárias sob RLS; funções internas não são expostas diretamente a authenticated. service_role preserva acesso administrativo. Essa mudança requer testes de regressão.
- Trigger de Auth e configuração do Storage reproduzidos a partir das consultas de 28/11/2026.
- Nenhum registro comercial, usuário ou arquivo da RMSLogis é incluído. A única inserção de negócio é a configuração inicial genérica.

## Pendências antes de liberar

- Validar a execução dos quatro SQLs e da migration de employee-docs em ambiente vazio; não houve execução real neste preparo.
- Conferir a exposição de dados privados pelas RPCs de entregadores (get_driver_details permite admin e operador) e o comportamento de update_driver com payload parcial. Não foram alteradas regras de negócio.
- Conferir histórico de migrations antes de adotar Supabase CLI: a migration de employee-docs já foi aplicada manualmente na RMSLogis; não reaplicar nela.
- Desativar cadastro público na RMSLogis em correção separada e verificar usuários já existentes, pois a criação automática de perfil operador torna cadastro público um risco.
- Configurar backups independentes e testar restauração.
