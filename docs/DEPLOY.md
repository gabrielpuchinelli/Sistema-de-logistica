# Deploy e validação

## Escopo

Este documento descreve o processo de teste e publicação do LoggiCore por unidade.

## Build por unidade

Vincule o mesmo repositório GitHub a um projeto de hospedagem por unidade, no Cloudflare Pages ou na Vercel. Cada unidade usa a URL e a chave pública de seu próprio projeto Supabase, que mantém seus dados, usuários e documentos. Use um Supabase independente para testes e previews.

O comando `npm run build` usa apenas módulos nativos do Node.js 22. O script recria `dist/` a partir de uma lista explícita de arquivos públicos. Documentação, scripts de build e administrativos, migrations, backups e arquivos de ambiente ficam fora dessa lista.

### Referência de produção da RMSLogis

Configuração confirmada pelo responsável no painel da Vercel em 30/11/2026. Os valores abaixo registram o estado atual do projeto. A configuração para a próxima versão será definida e autorizada separadamente.

| Item | Estado confirmado |
| --- | --- |
| Projeto, domínio e plano | `rmslogis`, `rmslogis.vercel.app`, Hobby |
| Produção | Branch `main`, commit `fe71bc4`, publicado em 19/11/2026 em Production, Ready / Current. Merge da branch `feature/employee-details`. |
| Preview | Demais branches sem ambiente atribuído |
| Framework e raiz | Other, `./` |
| Build, saída, instalação e desenvolvimento | Overrides desativados. Build, saída e instalação no modo automático. |
| Node.js no painel | 24.x |
| Automação | Ignored Build Step em Automatic, Prioritize Production Builds habilitado e nenhum Deployment Check configurado. |
| Infraestrutura e retenção | Build Machine Basic e retenção de 30 dias nas quatro categorias do painel. |
| Variáveis | Nenhuma cadastrada |

Os commits `ab4ae91` e `8d78a11` falharam em Preview da `feature/multi-client-foundation`. Os logs confirmam a ausência das oito variáveis exigidas na época, `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `CLIENT_ID`, `CLIENT_NAME`, `CLIENT_LOGO`, `BRAND_PRIMARY`, `BRAND_SECONDARY` e `BRAND_ACCENT`. O aviso sobre Node.js apareceu nos logs. A falha ocorreu na validação das variáveis. Os deploys antigos ficam como registro do diagnóstico.

A árvore de `fe71bc4` e o código candidato não contêm `vercel.json` ou `vercel.ts`. O commit em produção tem `supabase-config.js` versionado. Na branch candidata, `package.json` declara o comando de build e `engines.node` em `22.x`, que a Vercel pode usar no lugar da versão selecionada no painel. Confirme a versão efetiva no log do próximo build autorizado. O diretório de saída deve ser definido no projeto de destino. [Configuração de projeto](https://vercel.com/docs/project-configuration) · [Versões do Node.js](https://vercel.com/docs/functions/runtimes/node-js/node-js-versions)

O plano Hobby se restringe a uso pessoal, não comercial. Antes de uma implantação destinada à operação comercial, inclusive homologação quando fizer parte desse uso, o titular deve confirmar que o plano ou contrato escolhido permite a atividade. Esta preparação não inclui contratação nem upgrade. [Plano Hobby](https://vercel.com/docs/plans/hobby) · [Termos da Vercel](https://vercel.com/legal/terms)

### Configuração de hospedagem

| Campo | Cloudflare Pages | Vercel |
| --- | --- | --- |
| Framework Preset | `None` (sem framework) | `Other` |
| Root Directory | Raiz do repositório | Raiz do repositório |
| Build Command | `npm run build` | `npm run build` com **Override** |
| Diretório de saída | `dist` em **Build output directory** | `dist` em **Output Directory**, com **Override** |
| Node.js | `22.x` na imagem de build v3 | `22.x` em **Node.js Version** |

No Cloudflare, use **Workers & Pages** e crie um projeto **Pages** com integração Git. Selecione a branch de produção e cadastre as variáveis de build em **Settings → Environment variables** para **Production** e **Preview** conforme o uso. Se a imagem do projeto usar outra versão de Node.js, defina `NODE_VERSION` com uma versão 22.x. O Pages pode redirecionar `/dashboard.html` para `/dashboard`. A página permanece no mesmo nível, então seus links e scripts relativos continuam resolvendo na raiz do site. [Integração Git no Cloudflare Pages](https://developers.cloudflare.com/pages/get-started/git-integration/) · [Configuração de build](https://developers.cloudflare.com/pages/configuration/build-configuration/) · [Imagem de build](https://developers.cloudflare.com/pages/configuration/build-image/) · [Rotas estáticas](https://developers.cloudflare.com/pages/configuration/serving-pages/)

No Vercel, configure os campos em **Settings → Build and Deployment** e cadastre as variáveis em **Settings → Environment Variables** para **Production** e **Preview** conforme o uso. [Configuração de builds no Vercel](https://vercel.com/docs/builds/configure-a-build) · [Variáveis de ambiente](https://vercel.com/docs/environment-variables)

### Variáveis da aplicação

Cadastre as dez variáveis obrigatórias por projeto e por ambiente. Insira as cores sem aspas nos painéis de hospedagem. Para o build local, copie `.env.example` para `.env.local` e mantenha as cores entre aspas. O build usa exclusivamente o ambiente do processo quando recebe qualquer variável da aplicação por ele ou detecta Vercel ou Cloudflare Pages. Fora desses casos, lê a configuração completa em `.env.local`. Mantenha esse arquivo local e fora da publicação.

| Variável obrigatória | Valor |
| --- | --- |
| `SUPABASE_URL` | URL HTTPS do projeto Supabase. HTTP é aceito em loopback para testes locais. |
| `SUPABASE_ANON_KEY` | Chave pública `sb_publishable_…` ou chave `anon` legada do mesmo projeto. |
| `EXPECTED_SUPABASE_URL` | URL esperada para o destino, conferida no projeto Supabase da unidade. |
| `CLIENT_ID` | Identificador estável da implantação, em minúsculas, com letras, números e hífens entre segmentos. |
| `EXPECTED_CLIENT_ID` | Identificador previsto para o projeto e o ambiente de publicação. |
| `CLIENT_NAME` | Nome exibido na interface e nos títulos das páginas. |
| `CLIENT_LOGO` | URL HTTPS pública, sem credenciais, parâmetros ou fragmentos. Use `rms-logo.svg` para o logotipo RMS já incluído. |
| `BRAND_PRIMARY` | Cor principal `#RRGGBB`, usada em botões e outros controles. |
| `BRAND_SECONDARY` | Cor secundária `#RRGGBB`, usada no menu e no painel de login. |
| `BRAND_ACCENT` | Cor de destaque `#RRGGBB`, usada em estados de foco e destaques. |

Opcionalmente, defina `LOGIN_BRAND_TITLE` para personalizar o título visível do login. O padrão é `CLIENT_NAME`.

### Identidade LoggiCore

Os arquivos da marca ficam em `assets/brand/loggicore/`. Use os caminhos aprovados abaixo para incluir as imagens no próprio build. URLs de imagem externas continuam aceitas em HTTPS sem parâmetros, fragmentos ou credenciais.

| Variável | Valor LoggiCore |
| --- | --- |
| `CLIENT_NAME` | `LoggiCore` |
| `CLIENT_SUBTITLE` | `Sistema de Gestão Logística` |
| `CLIENT_LOGO` | `assets/brand/loggicore/logo.png` |
| `CLIENT_HEADER_LOGO` | `assets/brand/loggicore/logo-horizontal.png` |
| `CLIENT_FAVICON` | `assets/brand/loggicore/favicon.png` |
| `BRAND_PRIMARY` | `#2563EB` |
| `BRAND_SECONDARY` | `#0F172A` |
| `BRAND_ACCENT` | `#06B6D4` |
| `BRAND_BACKGROUND` | `#F1F5F9` |
| `BRAND_FONT` | `Inter` |

Para o login LoggiCore, mantenha `LOGIN_BRAND_TITLE` vazio ou use `LoggiCore`. O build publica as imagens locais selecionadas e inclui a fonte local somente quando configurada. A cor de fundo opcional ativa a apresentação personalizada. O build inclui a paleta, os títulos, os logotipos e o favicon diretamente no HTML de cada página. A identidade é aplicada antes da primeira pintura e independe da inicialização do Supabase. Sem as opções adicionais, o layout e a tipografia anteriores continuam disponíveis.

### Caslu Log

No ambiente de produção já vinculado ao cliente `cliente02`, use `CLIENT_NAME=Caslu Log`, `CLIENT_LOGO=assets/brand/caslu-log/logo.jpg`, `BRAND_LAYOUT=stacked`, `BRAND_PRIMARY=#101E48`, `BRAND_SECONDARY=#101E48`, `BRAND_ACCENT=#FFCE00`, `BRAND_BACKGROUND=#F1F5F9` e `BRAND_FONT=Inter`. Remova os valores antigos de `CLIENT_HEADER_LOGO`, `CLIENT_SUBTITLE` e `LOGIN_BRAND_TITLE` ou defina `LOGIN_BRAND_TITLE=Caslu Log`. Para usar a própria marca no favicon, defina `CLIENT_FAVICON=assets/brand/caslu-log/logo.jpg`. Mantenha o Supabase e os identificadores esperados do cliente02.

Para reproduzir a aparência atual da RMSLogis, use `rmslogis` em `CLIENT_ID` e `EXPECTED_CLIENT_ID`, `RMSLogis` em `CLIENT_NAME`, `rms-logo.svg` em `CLIENT_LOGO`, as cores `#0b6842`, `#00472a` e `#f6c400` nessa ordem e `LogiCore` em `LOGIN_BRAND_TITLE`. A URL e a chave pública devem vir do projeto de destino.

`dist/supabase-config.js` publica `window.LOGGICORE_CONFIG` com os grupos `supabase`, `client` e `brand`. Use somente informações públicas nesses campos. O build exige as variáveis obrigatórias, compara a identidade com os valores esperados, rejeita chaves privadas no campo da chave e compara a referência de um JWT `anon` legado quando a URL é `<ref>.supabase.co`. A chave `publishable` é opaca. A validade da chave e a associação com o projeto precisam de conferência no Supabase. Se a validação falhar, o build encerra com erro e remove a saída anterior. [Chaves de API do Supabase](https://supabase.com/docs/guides/getting-started/api-keys)

### Conferência antes da publicação

1. Registre o projeto de hospedagem, o ambiente, o identificador da unidade e a URL Supabase esperados a partir do cadastro da implantação. Use essa referência para preencher as duas variáveis `EXPECTED_*`.
2. No painel do projeto Supabase esperado, confira a URL e obtenha a chave pública do mesmo projeto. Compare o par com o ambiente de destino na hospedagem. Se todos os valores forem copiados de outro ambiente juntos, o build local terá uma configuração coerente para o destino errado.
3. Confira `client.id`, `supabase.url` e a chave pública no `supabase-config.js` do artefato destinado à publicação, comparando a chave diretamente com o painel, sem colar o valor em logs ou chamados. Em homologação, confirme login e logout com usuário fictício do projeto esperado.

### Preparação da homologação na Vercel

1. O titular cria um projeto Supabase vazio, por exemplo `loggicore-homolog`, e registra a referência do projeto. A instalação do SQL, a configuração do Auth e a criação das contas fictícias estão no [guia do baseline](../supabase/baseline/README.md). Use duas empresas fictícias e documentos sem dados pessoais. O Cloudflare Pages permanece disponível no guia para uso futuro.
2. Em uma conta ou equipe Vercel autorizada para o uso previsto, crie um projeto vazio dedicado. Com a CLI já autenticada na equipe correta, `vercel project create loggicore-homolog --scope <equipe>` cria o projeto sem importar o GitHub nem publicar. Mantenha a integração Git desligada para o primeiro deploy manual. [Comandos de projeto da Vercel](https://vercel.com/docs/cli/project)
3. Em **Settings → Build and Deployment** do novo projeto, selecione Other, raiz `./`, Node.js `22.x`, override de Build Command para `npm run build` e override de Output Directory para `dist`. Deixe a instalação automática.
4. Em **Settings → Environment Variables**, cadastre as dez variáveis abaixo apenas para Preview se o primeiro deploy for de teste. Se houver posterior aprovação para servir o domínio estável da homologação, cadastre o mesmo conjunto fictício também em Production **desse projeto de homologação**. Na Vercel, Production designa o domínio estável do projeto selecionado. [Ambientes da Vercel](https://vercel.com/docs/deployments/environments)
5. Pare antes do primeiro deploy. Registre os nomes e identificadores dos projetos, a referência Supabase e a conclusão do baseline. Senhas e chaves administrativas permanecem nas contas do titular.

| Variável | Valor para a homologação |
| --- | --- |
| `SUPABASE_URL` | URL HTTPS exibida no projeto Supabase de homologação |
| `EXPECTED_SUPABASE_URL` | A mesma URL, conferida pela referência de destino |
| `SUPABASE_ANON_KEY` | Chave pública `sb_publishable_…` do projeto de homologação |
| `CLIENT_ID` | `loggicore-homolog` |
| `EXPECTED_CLIENT_ID` | `loggicore-homolog` |
| `CLIENT_NAME` | `LoggiCore Homologação` |
| `CLIENT_LOGO` | URL HTTPS pública do logotipo fictício, sem credenciais, consulta ou fragmento |
| `BRAND_PRIMARY` | `#155E75` |
| `BRAND_SECONDARY` | `#164E63` |
| `BRAND_ACCENT` | `#F59E0B` |

### Testes de aceitação em homologação

| Área | Cenário e resultado esperado |
| --- | --- |
| Isolamento | Confira a identidade do artefato e os destinos das chamadas de Auth, dados e Storage. Cadastre uma rota e um documento fictícios com marcador de homologação e confirme a persistência no projeto independente após recarregar. Com um segundo projeto descartável, se disponível, confirme que o mesmo login, marcador e arquivo estão ausentes nele. A produção da RMSLogis fica fora dos testes. |
| Autenticação | Em sessões separadas, execute login válido, senha incorreta, logout e acesso direto sem sessão. Confira os papéis e verifique que o cadastro público e o login anônimo estão desativados. |
| Permissões | O operador deve acessar Dashboard, Entregadores, Nova Saída e Fechamento. Valide uma saída e seu fechamento fictício pelo fluxo normal. Confira a recusa das páginas administrativas e das operações protegidas de Recebimentos, Funcionários e gravação de Configurações. O admin deve executar os fluxos administrativos com seus próprios privilégios. Registre também quais campos fictícios a RPC `get_driver_details` retorna para cada papel. |
| Storage | Confirme que `driver-docs` e `employee-docs` são privados. Use um PDF fictício para validar o upload de entregador pelo operador, a leitura do documento via URL assinada pelo admin e a recusa de leitura pelo operador. Para `employee-docs`, confira upload e leitura pelo admin e a recusa para operador. Verifique que a URL direta do objeto exige autorização e que a URL assinada expira após 60 segundos, em uma nova requisição sem cache. |
| Paginação | Mantenha o limite de resposta em 1.000. Prepare 1.005 rotas fictícias válidas no novo projeto, com IDs únicos e identificáveis. Após recarregar, confira as duas faixas `0–999` e `1000–1999`, a contagem de IDs únicos e a presença dos cinco últimos registros no Histórico. |
| Publicação e rollback | Compare a identidade e a URL do artefato com o projeto de destino. Depois de dois deploys estáveis autorizados no domínio de homologação, ensaie o retorno ao anterior e confirme que a versão mudou e os registros fictícios continuam no mesmo banco. |

### Publicação controlada na Vercel e rollback

1. Após autorização de commit, registre o SHA aprovado no repositório central. Use uma cópia de trabalho desse SHA sem arquivos de ambiente locais. Execute `npm test` e confira projeto Vercel, equipe, ambiente e referência Supabase. A autorização de publicação é separada do commit e do push.
2. Após autorização de deploy, faça o primeiro Preview com `vercel deploy --project <id-de-homologacao> --scope <equipe>` e valide sua URL. Se for aprovado um domínio estável nesse projeto, prepare um build com as variáveis do ambiente Production da homologação e valide-o antes de promover. [Destino explícito na CLI](https://vercel.com/docs/cli/global-options) · [Promoção manual](https://vercel.com/docs/deployments/promoting-a-deployment)
3. Antes de uma futura atualização autorizada da RMSLogis, confirme no painel o deployment **Current** e a elegibilidade do anterior para rollback. Use `fe71bc4` como referência histórica da Etapa 2. Registre os SHAs, as URLs dos deployments, a versão do banco e o domínio. Defina antes da atualização se um merge em `main` poderá promover o build automaticamente.
4. Se for necessário reverter, selecione o deployment anterior do mesmo projeto no painel e valide o domínio, a identidade, a conexão Supabase e os fluxos essenciais. A Vercel reutiliza o artefato e as variáveis da publicação antiga. Em Hobby, o rollback instantâneo se limita ao deploy anterior elegível. Se ele estiver indisponível, reconstrua a partir do SHA anterior com a configuração compatível daquele projeto. Qualquer recuperação de banco é um procedimento separado. [Instant Rollback](https://vercel.com/docs/instant-rollback) · [Retenção de deployments](https://vercel.com/docs/deployment-retention)

---

# 1. Princípio

O sistema está em uso real.

Nenhuma alteração deve ser tratada como concluída apenas porque o código "parece correto".

Fluxo recomendado:

```text
alteração local
    ↓
revisão do diff
    ↓
teste local
    ↓
teste dos fluxos afetados
    ↓
commit
    ↓
push
    ↓
deploy
    ↓
smoke test em produção
```

---

# 2. Antes de começar

Verificar estado do repositório:

```bash
git status
```

Identificar a branch atual:

```bash
git branch --show-current
```

Evitar misturar mudanças não relacionadas no mesmo commit.

---

# 3. Antes do commit

Executar:

```bash
git diff --check
```

Revisar:

```bash
git diff
```

Confirmar:

- nenhum segredo foi adicionado;
- nenhum arquivo fora do escopo foi alterado;
- nenhuma chave `service_role` foi incluída;
- nenhuma configuração privada foi exposta;
- nenhuma alteração de banco foi embutida sem migration.

---

# 4. Testes mínimos de frontend

## Login

Testar:

- login válido;
- sessão existente;
- logout;
- redirecionamento de página protegida.

## Admin

Testar pelo menos:

- Dashboard;
- Entregadores;
- Nova Saída;
- Fechamento;
- Histórico;
- Relatório Diário;
- Fechamento Semanal;
- Fechamento Quinzenal;
- Pagamentos;
- Funcionários;
- Configurações.

## Operador

Confirmar que o menu permanece limitado a:

- Dashboard;
- Entregadores;
- Nova Saída;
- Fechamento.

Testar também que operações permitidas continuam funcionando.

---

# 5. Teste crítico de Nova Saída

Antes de deploy de mudanças em rotas:

1. selecionar entregador;
2. selecionar empresa;
3. confirmar valor unitário;
4. informar quantidade válida;
5. registrar saída;
6. confirmar mensagem de sucesso;
7. confirmar que aparece em "Saídas em aberto";
8. atualizar a página;
9. confirmar que continua aparecendo;
10. verificar o registro no Supabase.

---

# 6. Teste crítico de Fechamento

1. selecionar rota aberta;
2. informar retornados válidos;
3. informar desconto, quando aplicável;
4. fechar;
5. confirmar que deixa de ser rota aberta;
6. confirmar que aparece como fechada;
7. conferir Dashboard;
8. conferir Histórico;
9. conferir entrada de galpão relacionada quando houver;
10. conferir valores.

---

# 7. Teste do Histórico

Verificar:

- quantidade de registros;
- busca;
- ordenação;
- edição;
- exclusão autorizada;
- exportação.

## Regressão histórica importante

O sistema já atingiu mais de 1000 registros em `routes`.

Após alterações em `loadState()` ou `supabase-client.js`, testar explicitamente que registros acima da primeira faixa de 1000 continuam sendo carregados.

A presença de `loadAllRows()` deve ser preservada até que o sistema use consultas por página/período.

---

# 8. Testes financeiros

Mudanças que afetem:

- `routeTotal`;
- desconto;
- entregues;
- retornados;
- pagamento;
- recebimentos;
- fechamento semanal;
- fechamento quinzenal;

devem ser comparadas com casos conhecidos antes/depois.

Nunca aceitar pequenas diferenças de valor como "erro de arredondamento" sem investigar.

---

# 9. Teste de documentos

Para alterações em Entregadores/Storage:

- upload de documento;
- leitura do caminho salvo;
- geração de URL assinada;
- abertura do documento;
- substituição;
- remoção do arquivo antigo quando aplicável.

Não usar dados pessoais reais em testes públicos.

---

# 10. Mudanças somente de documentação

Para alterações somente `.md`:

```bash
git diff --check
```

é suficiente como verificação técnica básica, além da revisão manual.

Não é necessário executar testes operacionais se nenhum código mudou.

---

# 11. Mudanças no Supabase

Alteração de frontend e alteração de banco devem, preferencialmente, ser separadas.

Antes de qualquer mudança de banco:

- criar SQL em `supabase/migrations/`;
- revisar impacto;
- confirmar dependências no frontend;
- confirmar estratégia de recuperação;
- verificar backup adequado;
- aplicar somente no ambiente autorizado;
- validar a migration antes do deploy dependente dela.

Não alterar produção automaticamente pelo Codex.

---

# 12. Ordem para mudança banco + frontend

Quando o frontend depender de nova estrutura de banco, preferir compatibilidade progressiva.

Exemplo:

```text
1. migration compatível com código antigo
2. verificar banco
3. publicar frontend novo
4. validar
5. somente depois remover compatibilidade antiga
```

Evitar:

```text
migration destrutiva
        ↓
frontend ainda antigo
        ↓
sistema indisponível
```

---

# 13. Commits

Preferir commits pequenos e descritivos.

Exemplos:

```text
docs: document current architecture
fix: paginate Supabase state loading
refactor: extract date utilities
refactor: isolate history rendering
perf: paginate history queries
db: add route query indexes
```

Não combinar documentação, refatoração extensa e migration estrutural no mesmo commit.

---

# 14. Depois do deploy

Realizar smoke test curto em produção:

```text
login
dashboard
nova saída
histórico
```

Se o deploy afetar fechamento/pagamento, testar esses módulos também.

Verificar console do navegador para erros inesperados.

---

# 15. Rollback

## Frontend

Quando possível:

- identificar commit anterior funcional;
- reverter o commit problemático ou redeployar versão conhecida;
- evitar editar arquivos diretamente em produção.

## Banco

Rollback de banco exige cuidado.

Não executar SQL inverso improvisado em produção.

Usar:

- migration corretiva revisada;
- backup/restauração quando realmente necessário;
- validação dos dados afetados.

---

# 16. Checklist resumido

```text
[ ] git status revisado
[ ] diff revisado
[ ] git diff --check sem erro
[ ] nenhum segredo adicionado
[ ] testes do módulo alterado concluídos
[ ] admin verificado quando aplicável
[ ] operador verificado quando aplicável
[ ] Supabase validado quando aplicável
[ ] regressão >1000 registros considerada
[ ] commit pequeno
[ ] push/deploy somente após aprovação
[ ] smoke test após deploy
```
