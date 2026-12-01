# Baseline LoggiCore — instalação inicial

Estado: candidato para validação em um projeto Supabase novo. Não executar em produção existente.

## Ordem de instalação manual

1. No painel Supabase, selecione a organização autorizada e crie um projeto vazio, por exemplo `loggicore-homolog`. Use uma senha de banco exclusiva, guardada no gerenciador de senhas, e anote a referência do projeto. Aguarde a conclusão do provisionamento.
2. Confirme a referência no painel antes de abrir o **SQL Editor**. Verifique a versão do PostgreSQL, a existência das tabelas gerenciadas e se os objetos da aplicação ainda estão ausentes. A origem do baseline usava PostgreSQL 17.11. Use os serviços e extensões gerenciados do projeto novo.

   ```sql
   select
       current_user,
       current_setting('server_version') as postgres_version,
       to_regclass('auth.users') as auth_users,
       to_regclass('storage.buckets') as storage_buckets,
       to_regclass('storage.objects') as storage_objects,
       to_regclass('public.app_settings') as app_settings;
   ```

3. Em **Authentication**, desative cadastro público e login anônimo, habilite o provedor de e-mail e mantenha a confirmação de e-mail. [Configuração do Supabase Auth](https://supabase.com/docs/guides/auth/general-configuration)
4. No **SQL Editor** da homologação, execute cada arquivo inteiro como `postgres`, em uma consulta separada. Confirme o sucesso de cada passo antes de avançar. Se algum falhar, registre o nome do arquivo e a mensagem e interrompa a sequência.

   1. [01_public_schema.sql](01_public_schema.sql)
   2. [02_auth.sql](02_auth.sql)
   3. [03_storage.sql](03_storage.sql)
   4. [20261119000000_add_employee_docs.sql](../migrations/20261119000000_add_employee_docs.sql), uma única vez
   5. [04_initial_settings.sql](04_initial_settings.sql)

5. Confira se os buckets `driver-docs` e `employee-docs` estão como privados e se `public.app_settings` contém o registro `system`. Em seguida, crie as contas de teste.

## Contas fictícias de homologação

1. Em **Authentication → Users → Add user**, crie diretamente duas contas com e-mail e senha exclusivos de teste, por exemplo `admin-homolog@loggicore.test` e `operador-homolog@loggicore.test`. Se o painel oferecer confirmação administrativa, use-a para as contas fictícias, mantendo a confirmação de e-mail ativa no projeto. Guarde as senhas localmente. [Gerenciamento de usuários](https://supabase.com/docs/guides/auth/users)
2. Anote os dois UUIDs no painel. O trigger deve criar ambos os perfis com papel `operador`. Confira os UUIDs e papéis em `public.profiles`. Promova somente a conta fictícia de admin executando o SQL abaixo após substituir o marcador pelo UUID dela. O comando deve devolver uma linha com papel `admin`. Confira em seguida que o segundo perfil continua como `operador`.

   ```sql
   update public.profiles
   set role = 'admin'
   where id = '<UUID_DA_CONTA_ADMIN_DE_HOMOLOGACAO>'::uuid
     and role = 'operador'
   returning id, role;
   ```

3. Depois da primeira publicação autorizada, entre com os dois papéis e execute os [testes de aceitação](../../docs/DEPLOY.md#testes-de-aceitação-em-homologação). Cadastre empresas, tarifas, entregadores, rotas e documentos exclusivamente fictícios.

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
