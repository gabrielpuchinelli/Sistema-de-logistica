# Aplicação e recuperação da correção de dados privados dos entregadores

**Destino autorizado para preparação:** LoggiCore da segunda cliente, unidade `cliente02`, Supabase `fgsarfetymmnduswmgkd`. A aplicação externa depende de nova autorização. O frontend publicado continua usando as mesmas assinaturas.

## Antes da aplicação

1. Confirme a referência do projeto no painel. Execute [driver-rpcs-cliente02-readonly.sql](driver-rpcs-cliente02-readonly.sql) e archive as definições, a titularidade e os privilégios efetivos e explícitos das funções. Guarde também a listagem das políticas e a privacidade do bucket. Mantenha o arquivo protegido e separado dos arquivos da RMSLogis.
2. Confira o ponto de partida aprovado. Nenhum dos oito campos privados consta em `drivers.payload`, e as definições instaladas correspondem ao diagnóstico. Se o resultado divergir, revise a migration antes de aplicá-la.
3. Revise o backup e o procedimento de recuperação aplicáveis ao projeto. Garanta um ponto de recuperação para os dados operacionais e privados e preserve o backup independente de documentos. Esta alteração afeta definições de funções e grants e não inclui regravação de registros.

## Aplicação autorizada

No SQL Editor do projeto conferido, execute o conteúdo completo de [20261207000000_protect_driver_private_rpcs.sql](../supabase/migrations/20261207000000_protect_driver_private_rpcs.sql) em uma única execução. O arquivo abre e conclui uma transação. Um erro antes de `COMMIT` exige encerrar a transação com `ROLLBACK` se a conexão continuar aberta. Registre a aplicação e a versão no controle da unidade. O procedimento manual aplica apenas a migration revisada. Uma sincronização geral de migrations tem escopo diferente.

## Validação após aplicação

Execute novamente [driver-rpcs-cliente02-readonly.sql](driver-rpcs-cliente02-readonly.sql). Nas três funções corrigidas, confirme `SECURITY DEFINER`, `search_path` vazio, `anon_executa = false` e execução concedida a `authenticated` e `service_role`. A ACL efetiva de `PUBLIC`, identificada por grantee 0, não deve incluir `EXECUTE` nessas funções. Compare o corpo instalado com a migration, confira que `register_driver` e seu grant continuam iguais e compare as políticas e o bucket com a fotografia anterior. A contagem de chaves privadas em `drivers.payload` deve continuar em zero.

Com autorização para teste externo e dados exclusivamente fictícios, confirme o cadastro inicial pelo operador, a edição de telefone e a ativação e inativação. Compare os oito campos privados antes e depois em sessão admin, inclusive os dois caminhos de documentos e o Pix. Confira que a resposta de `update_driver` para o operador contém somente dados operacionais e que as chamadas protegidas de detalhe e edição de Pix são recusadas para esse perfil. Como admin, confirme a consulta completa, a edição parcial, uma limpeza explícita e a recusa de Pix com chave preenchida e tipo inválido. O [teste SQL local](../test/driver-privacy.local.sql) cobre esses casos com dados fictícios e reverte a transação de teste.

## Recuperação

Se a transação falhar antes do commit, confirme com as consultas de leitura que as definições, os proprietários e os grants anteriores permanecem vigentes. Se houver regressão após o commit, interrompa a operação afetada e capture o erro e as definições atuais. Priorize uma correção que mantenha o bloqueio de acesso privado pelo operador.

Se a recuperação exigir restaurar definições anteriores, use o snapshot do próprio projeto e restaure as três funções e ACLs em uma única transação revisada e autorizada. A definição anterior reabre os riscos de leitura privada ou de perda de dados por edição operacional. A restauração dessa versão só é aceitável com a operação afetada isolada e autorização específica. Depois, valide funções, grants, políticas e integridade. Qualquer recuperação de dados ou documentos requer processo separado.

## Frontend e RMSLogis

A correção é compatível com o frontend atual. O operador envia identificador e campos operacionais ao editar ou alternar status, e o cadastro inicial continua em `register_driver`. A página administrativa atualmente usa o fluxo existente de `saveState`; a migration corrige as edições administrativas feitas pela RPC `update_driver` e mantém esse fluxo administrativo do frontend.

Use [driver-rpcs-rmslogis-readonly.sql](driver-rpcs-rmslogis-readonly.sql) apenas no projeto RMSLogis. O arquivo é de diagnóstico e não chama as RPCs nem altera o banco.
