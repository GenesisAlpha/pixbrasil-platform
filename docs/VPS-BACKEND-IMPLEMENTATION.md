# Implementação do backend PiXBrasil na VPS

## Estado inicial

| Superfície | Evidência | Trabalho pendente |
|---|---|---|
| Código | `GenesisAlpha/pixbrasil-platform`, branch `main`; referência inicial `a56d9f9` | Implementar e testar a instalação limpa |
| Vercel `orbia7/pixbrasil-platform` | Deploy original `READY`; domínios verificados | Validar o portal no novo deploy ligado ao Supabase dedicado |
| Vercel `orbia7/pixbrasil-platform-rjko` | Domínio Admin verificado; build original falhou por falta de configuração Supabase | Validar novo deploy, MFA e permissões |
| Supabase `caycwnnuhsvhpcykllhx` | Projeto dedicado confirmado para instalação limpa | Criar fundação financeira independente e bootstrap administrativo |
| VPS partilhada com XPAY.EXPERT | Destino definido; inventário e acesso operacional pendentes | Confirmar capacidade, ingress, DNS, TLS e condições de rollback |
| API pública | `api.pixbrasil.org` é o endereço previsto | Confirmar resolução, publicar após testes e verificar o SHA servido |

O deploy de um frontend confirma o build. A aceitação operacional requer autenticação e a API da VPS com o schema correto. O histórico da instalação antiga permanece documentado na auditoria.

## 1. Inventário da VPS

- Usar o mesmo host da XPAY.EXPERT, com MBWAY.PRO previsto para a etapa seguinte. Executar `bash infra/vps/preflight.sh` no host e guardar o inventário real no espaço operacional privado.
- Confirmar identidade e acesso SSH/SSM, Docker/Compose, CPU, RAM durante build e carga, disco, logs, reserva para XPAY e responsável pelo proxy. Registar os checks de saúde da XPAY antes da janela.
- Manter diretório, utilizador operacional, segredos, rede interna, Redis, volumes e credenciais de backup próprios. O Compose existente usa `platform_edge` como rede externa. Validar se é a rede do proxy existente e integrar apenas a API. Redis permanece sem porta publicada. Se o proxy correr no host, usar um override com bind em loopback e porta livre confirmada. O hostname de container do Caddyfile pressupõe proxy em Docker.
- Validar as regras no proxy existente e recarregá-lo de forma controlada. Reservar `api.pixbrasil.org` para a VPS. Os domínios do site e do Admin ficam na Vercel.

## 2. Fundação Supabase independente

O diretório `db/` contém migrações incrementais de uma instalação anterior. `db/pixbrasil/001_foundation.sql` já exige `public.accounts`, `public.providers` e `public.provider_accounts`. O repositório carece do DDL base que cria esses objetos e do bootstrap completo das funções que `db/core/005_function_search_path_hardening.sql` altera. Executar os ficheiros em ordem alfabética falharia numa base virgem.

1. Fazer o inventário dos objetos usados por API, Auth, financeiro e webhooks. Versionar um baseline instalável para `public`, `pixbrasil` e `controlplane`, com as extensões necessárias e integração com `auth` e Vault do projeto dedicado. Preservar nomes de tabelas úteis ao código existente. Projetar permissões de migração e execução distintas, incluindo acesso mínimo a segredos no Vault.
2. Fixar uma ordem explícita. Primeiro os objetos base e assets, depois domínio Pix, admin e índices, em seguida funções financeiras e hardening. Substituir os seeds históricos por seeds mínimos com providers e execução live desativados. Excluir `005_novidades_pilot.sql`, `009_production_activation.sql`, drafts e quaisquer dados históricos.
3. Testar instalação e restauração numa base descartável com Auth/Vault equivalentes. Verificar FKs, funções, RLS e ausência de acesso direto a dados financeiros para `anon` e `authenticated`. Validar ledger, taxas, idempotência e separação entre tenants com dados sintéticos.
4. Aplicar a revisão testada ao projeto dedicado. Configurar URLs de Auth e redirecionamentos que o código efetivamente utiliza. Criar o primeiro administrador com MFA e RBAC e um merchant/loja de teste. Registar revisão aplicada, evidência de backup/restore e flags iniciais no runbook privado.

## 3. Variáveis e dependências

| Serviço | Configuração |
|---|---|
| Portal/site na Vercel | `NEXT_PUBLIC_SITE_URL=https://www.pixbrasil.org`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` do projeto dedicado. Definir explicitamente `PIXBRASIL_API_URL=https://api.pixbrasil.org` na ativação da API. |
| Admin na Vercel | Root Directory `apps/admin`, `NEXT_PUBLIC_SUPABASE_URL`, `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, `NEXT_PUBLIC_API_URL=https://api.pixbrasil.org` na ativação da API. O CSP utiliza os origins configurados. |
| API na VPS | Provisionar `/etc/pixbrasil/api.env` com permissões restritas. Usar `DATABASE_URL` com TLS, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` do projeto dedicado e `ADMIN_ORIGINS=https://admin.pixbrasil.org`. Dimensionar `DATABASE_POOL_MAX`. O Compose define porta interna, Redis, modo estrito e identificação do release. |
| Providers | Credenciais e segredos de webhook no Vault dedicado. Atribuir conexão por conta/loja conforme contrato do provider. |
| Preview | Usar configuração pública de um ambiente de teste para Admin. Evitar credenciais financeiras e dados de produção nos previews. |

Usar conexão direta via IPv6 quando suportada ou session pooler quando necessário em IPv4, de acordo com o painel Supabase. Confirmar TLS e conectividade a partir do container. Credenciais do PostgreSQL, service role, chaves privadas de carteira e segredos de providers ficam fora da Vercel. Os cookies do portal são específicos de cada host. Validar o login e os links no domínio escolhido para o portal, sem pressupor sessão partilhada entre `www` e `app`.

## 4. Subida e aceitação técnica

1. Fixar o SHA aprovado e executar CI web/Admin/API. Validar `docker compose -f infra/vps/docker-compose.yml config --quiet` após preparar o ficheiro de runtime. Construir a imagem com tag imutável e registar digest. O script `ops/deploy-api-prod.sh` segue a ponta de `main` e reinicia só a API, logo exige Redis já em execução. Para a primeira instalação, preparar Redis explicitamente e subir a revisão fixada. Evitar usar o script como mecanismo de rollback.
2. Com Pix e saques desativados, validar liveness `GET /api/health`, readiness `GET /api/health/ready`, SHA e `bash ops/verify-api-route-map.sh`. Readiness verifica conectividade e presença de schemas. Fazer também verificações funcionais de tabelas, permissões e Auth.
3. Validar proxy e certificado, publicar o DNS da API, confirmar CORS do Admin e testar os checks externamente. Confirmar que a XPAY continua saudável. Atualizar a configuração da API nos dois projetos Vercel e validar os novos deploys, rotas, login, sessão e autorização. Completar Admin MFA/RBAC e a experiência do merchant até uma cobrança sintética.
4. Registar SHA/digest, configuração, versão das migrações, checks, referência ao backup e plano de reversão. Monitorizar falhas de autenticação e webhooks, latência, fila de reconciliação, CPU/RAM e espaço em disco. Redigir segredos, tokens, CPF e dados de carteira nos logs.

## 5. Homologação financeira e saída

- Confirmar por escrito as condições PixGo de conta por merchant, carteira Liquid e reconciliação de liquidação. Começar com PixGo D+1 e um merchant de teste. MisticPay e outras rotas entram após homologação própria. Ativar apenas a rota aprovada para o piloto.
- Separar cobrança em BRL, confirmação do Pix, DePix a receber e entrega confirmada na carteira Liquid. D+1 é a previsão da rota. Mostrar DePix disponível só com evidência da entrega. Para autocustódia, o cliente controla a carteira e conserva as chaves.
- Testar CPF/CNPJ e titularidade, assinatura e confirmação no provider, reenvio/out-of-order, instabilidade, idempotência, taxas, divergências e falha após emissão. Uma tentativa com resultado incerto entra em reconciliação, sem nova emissão automática.
- A saída DePix→BRL depende de parceiro, cotação, custos, titularidade e confirmação do repasse. DePix→USDt permanece uma integração futura até haver método homologado. O payout manual legado em BRL não comprova disponibilidade de resgate DePix. O painel e a IA explicam apenas os percursos disponíveis.
- Fazer a homologação controlada da cobrança, entrega e saída antes de anunciar o fluxo completo. Registar evidências técnicas e aprovações aplicáveis sem dados pessoais.

## 6. Reversão e entrega à equipa de operações

Em caso de falha de readiness, degradação da XPAY, replay anormal ou divergência financeira, suspender a rota afetada e preservar os registos. Conduzir a reversão para imagem anterior por digest e configuração compatível. Em primeira instalação, remover/reverter apenas o ingress PiXBrasil e parar o seu projeto Compose. Reverter a aplicação e reconciliar antes de qualquer intervenção no banco. Para migração incompatível, decidir entre correção progressiva e recuperação a partir de backup testado, preservando eventos financeiros posteriores. Entregar a Antigravity/Hermes evidências, alertas, acessos com escopo e procedimento de recuperação.
