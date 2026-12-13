# PiXBrasil — Auditoria Integral do Estado Atual

**Missão:** GENESIS 001 — Auditoria Integral (etapa 1 do cronograma da missão)
**Repositório:** https://github.com/mgjexpert/pixbrasil-platform
**Branch auditado:** `main` (HEAD `dfa9506`)
**Data da auditoria:** 2026-12-13
**Executor:** Z.AI Engineering Agent (modo autónomo, P0)
**Classificação do documento:** interno / controle

---

## 1. Metodologia e base de evidência

A auditoria foi executada diretamente sobre o código-fonte real do repositório, sem depender de afirmações do README ou de documentação prévia. Procedimento:

| Item | Valor |
|---|---|
| Commits no histórico (`main` + todos os ramos) | 142 |
| Primeiro commit | `11be9b2` — 2026-09-17 ("Initial commit") |
| Último commit em `main` | `dfa9506` — 2026-09-22 |
| Ficheiros rastreados no working tree | 234 |
| Blobs únicos analisados no histórico completo | 570 |
| Módulos NestJS lidos integralmente | 12 módulos funcionais + config |
| Migrações SQL analisadas | 18 (5 `db/core` + 12 `db/pixbrasil` + 1 rascunho) |
| Páginas/aplicações frontend verificadas | site público, portal do cliente, terminal de cobrança, app admin |
| Scan de segredos | working tree + todos os blobs de todos os commits (ver secção 5) |

Ferramentas: leitura integral de código, análise de migrações SQL, análise do histórico Git, verificação de contratos OpenAPI × controllers reais, script dedicado de deteção de segredos (padrões: service-role keys, PATs GitHub, URLs Postgres com credenciais, chaves privadas, tokens Telegram, chaves `pix_`, AWS/Google/Stripe, bearer literals).

Ramificação `fix/genesis-audit-recovery`: existe e aponta para o **mesmo SHA do `main`** — não contém alterações. Não existem pull requests nem issues abertas no repositório.

---

## 2. Sumário executivo

O PiXBrasil está **substancialmente mais avançado do que a documentação existente sugere**: o backend NestJS, o motor de routing, a integração PixGo/MisticPay, o ledger, o admin e os webhooks são implementações **reais e defensivas** — não existem mocks financeiros no caminho de pagamento. O fluxo `create → provider → webhook verificado → settlement → ledger → Wallet BRL` existe ponta a ponta e está ativo em produção para o merchant operacional (`Novidades.Store`, 5 lojas, políticas ENFORCED, payout manual via Telegram).

Contudo, a auditoria identifica **um bloqueio crítico de arquitetura** e **lacunas de missão** que impedem a declaração de conclusão da GENESIS 001:

1. **BLOQUEIO CRÍTICO (secção 2 da missão):** dependência estrutural e operacional do **Atlas Financial Core** partilhado — base de dados física única, wallets/balances/ledger/providers/accounts/audit/vault em schemas partilhados (`public.*`, `controlplane.*`, `vault.*`). A independência absoluta exigida pela missão **não está cumprida**.
2. **20+ entregáveis documentais** obrigatórios (secção 30 da missão) não existiam antes desta auditoria; este documento é o primeiro.
3. **Camada AI-Native** (secções 17/18): **não implementada** — existe apenas uma página de prompt de engenharia (`src/app/docs/ai-setup/page.tsx`).
4. **Contrato de publicação da API:** OpenAPI emitida em 3.0.3 (a missão exige 3.1 coerente com a implementação).
5. **Inconsistências documentais localizadas** (Redis/BullMQ, D0 MisticPay) — detalhadas na secção 7.

Nenhum segredo real foi encontrado no repositório ou no seu histórico (secção 5).

---

## 3. Matriz de classificação — Backend (`services/api`, NestJS 12)

Vocabulário da missão: OPERATIONAL / PARTIAL / BROKEN / MOCK / DEMO / NOT IMPLEMENTED / EXTERNAL DEPENDENCY / DEPRECATED.

| Módulo | Ficheiros-chave | Classificação | Evidência |
|---|---|---|---|
| **payments** | `payments.service.ts` (930 linhas), `payment-live-execution.service.ts` (351), `provider-execution.ts` (124), `payments.controller.ts` | **OPERATIONAL** | Fluxo real com Idempotency-Key + fingerprint de payload, validação CPF/CNPJ com dígitos verificadores, insert `on conflict do nothing`, routing decision persistida, quote de taxas (route cost + platform fee), execução live condicionada a `routing_enforcement` + política ENFORCED; estados `SHADOW_ONLY`/`PENDING_PAYMENT`/`RECONCILIATION_REQUIRED`/`FAILED` tratados; 3 spec files |
| **providers** | `pixgo.adapter.ts` (357), `misticpay.adapter.ts` (331), `provider-adapter.ts`, `provider-adapter.registry.ts`, `provider-library.ts` | **OPERATIONAL** | Adaptador PixGo real: `POST {base}/payment/create`, header `X-API-Key`, campo **`receiver_cpf`** (divergência `customer_cpf` resolvida a favor do contrato atual), `external_id` usado como referência de recuperação (sem garantia de idempotência no provedor — tratado como tal); **HTTP 410 tratado como estado terminal válido** em `getCharge`; HMAC-SHA256 sobre `timestamp + "." + rawBody`, comparação `timingSafeEqual`, janela de replay 300 s; `healthCheck` real. MisticPay real (Basic/legacy ci+cs), sem suporte a recuperação por external_id nem assinatura de webhook — declarado na matriz de capacidades |
| **routing** | `routing-engine.ts` (271), `routing-engine.service.ts` | **OPERATIONAL** | 6 estratégias (PRIORITY_FAILOVER, WEIGHTED com hash estável, VOLUME_SPLIT por pressão relativa, HEALTH_AWARE, COST_AWARE, RULES); filtros: enabled, health, min/max amount, tiers, caps diários/mensais; decisão persistida com candidatos elegíveis/rejeitados e evidência; sticky key por intent+policy; failover cego **impedido** (resultado desconhecido → `RECONCILIATION_REQUIRED`, nunca segundo PIX automático) |
| **webhooks (recebidos)** | `webhooks.service.ts` (523), `webhooks.controller.ts` | **OPERATIONAL** | Verificação S2S antes de qualquer transição de estado; persistência durável `provider_webhook_events` com dedupe por `(connection, event_key)`; replay sinalizado; redação de payload antes de persistir; estados RECEIVED→PROCESSING→PROCESSED/FAILED/IGNORED |
| **merchant-webhooks (enviados)** | `merchant-webhooks.service.ts` (759), guard, controller | **OPERATIONAL** | Assinatura HMAC própria (`X-PiXBrasil-Signature v1=`), headers de evento/entrega/timestamp; proteção SSRF real (HTTPS obrigatório, resolução DNS + bloqueio de IPs privados/loopback/link-local/CGNAT/multicast); dedupe de entregas; retry com timer periódico; segredos com rotação; metadados internos filtrados antes de enviar ao merchant |
| **finance** | `financial-core.service.ts` (1001) | **OPERATIONAL** (com **EXTERNAL DEPENDENCY**) | Ledger de partidas dobradas real: `ledger_transactions` + `ledger_entries` balanceadas, `transactions`, `wallet_balances` (available/pending/reserved/blocked); settlements com `release_rules` por rail/asset (D0/D1/CUSTOM via `available_after_minutes`); reservas contabilísticas; payouts manuais com estados REQUESTED→…→COMPLETED (idempotência por chave); notificação Telegram opcional. **Toda a escrita contabilística ocorre no schema partilhado `public.*` do Atlas Financial Core** (ver secção 6) |
| **auth (admin)** | `admin-auth.service.ts`, guard, permissions | **OPERATIONAL** | Supabase Auth + validação JWT in-banda, RBAC DB (roles/permissions), execução **AAL2 obrigatória** quando `require_mfa`; spec presente |
| **client-auth** | `client-auth.service.ts` (146) | **OPERATIONAL** | Sessão Supabase + memberships de conta (OWNER/ADMIN/FINANCE/VIEWER) com KYC status |
| **merchant-auth** | `merchant-auth.service.ts` (102) | **OPERATIONAL** | API keys armazenadas apenas como **SHA-256 hash**, scopes, grants por loja, expiração, last_used_at |
| **admin** | `admin.service.ts` (1350), `admin.controller.ts` | **OPERATIONAL** | Control plane completo: provider library + capacidades, credenciais em Vault (só referências/fingerprints), teste de conexão, promoção a SHADOW/ENFORCED, merchants + API keys (criar/revogar), overviews (onboarding, stores, transactions, ledger, settlements, payouts, users, audit, system, risk, routing), fila de aprovações, confirm/reject de payouts |
| **client** | `client.service.ts` (962) | **OPERATIONAL** | Sessão multi-conta, overview financeiro (wallet, a receber, liquidações), Developer Center (API keys, webhooks com test/revoke), terminal de cobrança, polling de pagamento |
| **database** | `database.service.ts` (93) | **OPERATIONAL** | Pool `pg` com transações begin/commit/rollback; health check de schemas |
| **redis** | `redis.service.ts` (49) | **PARTIAL** | Usado **apenas** para health check (`ping`). BullMQ anunciado na documentação **não existe** no código (ver secção 7) |
| **health** | `health.controller.ts`, `runtime-health.service.ts` | **OPERATIONAL** | `/api/health` + `/api/health/ready` com snapshot de dependências |

---

## 4. Matriz de classificação — Frontend e Admin

### 4.1 Site público (`src/app`, Next.js 16 / React 19)

| Superfície | Classificação | Evidência |
|---|---|---|
| Landing `/` (hero, benefícios, confiança, PWA) | **OPERATIONAL** | Componentes reais (`src/components/marketing/*`, `visuals/brazil-network.tsx`, `devices/*`); PWA (manifest, sw.js, pwa-register) |
| `/business`, `/personal`, `/pricing`, `/how-it-works`, `/early-access`, `/support`, `/legal/[slug]` | **OPERATIONAL** | Páginas de conteúdo reais com `audience-product-page` |
| `/docs` + `/docs/api`, `/docs/webhooks`, `/docs/tracking`, `/docs/ai-setup` | **OPERATIONAL** | Documentação merchant com `copy-block`, tracking pixels de conversão, prompt de integração AI |
| Terminal de cobrança `/terminal` | **OPERATIONAL** | `terminal-client.tsx` (882 linhas): criação de cobrança via rota autenticada `/api/client/accounts/[id]/terminal/charge`, polling de estado, QR/Copia-e-Cola a partir de `action.copyPaste`/`action.qrCodeImage` |
| Login/registo `/login`, portal `/app` | **OPERATIONAL** | `client-login.tsx` (sessão HttpOnly `__Host-`), `client-portal.tsx`, dashboards Personal (302) e **Business (1886 linhas)** com Wallet BRL, stores, extrato, API keys, webhooks, payout |
| Rotas API do portal (`src/app/api/client/**`) | **OPERATIONAL** | 13 rotas proxy server-side para o backend NestJS (nunca expõem credenciais ao browser) |
| OpenAPI pública (`public/openapi.json`) | **PARTIAL** | Contrato coerente com os endpoints reais (`/payments/charge`, `/payments/{id}`, `/webhook-endpoints`+test/revoke) — mas em **OpenAPI 3.0.3** (a missão exige 3.1) |
| **Camada AI-Native** (secções 17/18 da missão) | **NOT IMPLEMENTED** | Nenhum gateway LLM, agentes, RAG, pgvector, registos de conversa ou ferramentas. Existe apenas o prompt de engenharia em `/docs/ai-setup`. A missão exige entrega desativada quando não houver gateway — atualmente simplesmente não existe |
| Checkout público partilhável / links de pagamento dedicados (secção 13) | **NOT IMPLEMENTED** | Não existe rota pública de checkout por cobrança; a cobrança ocorre via terminal autenticado ou API S2S |

### 4.2 Admin Control Plane (`apps/admin`, `admin.pixbrasil.org`)

| Superfície | Classificação | Evidência |
|---|---|---|
| Login / MFA / reset / forgot | **OPERATIONAL** | `auth-gate.tsx` + páginas reais |
| Shell + navegação (16 secções) | **OPERATIONAL** | `admin-shell.tsx` com 16 itens de navegação |
| Dashboard Overview | **OPERATIONAL** | `dashboard-overview.tsx` — dados reais de `/api/v1/admin/providers`, `/routing/overview`, `/approvals` |
| Providers / Gateway Vault / Routing Studio | **OPERATIONAL** | `provider-control-plane.tsx` (495): gestão de credenciais via Vault, teste de conexão, promoção de estado |
| Merchants / Control Plane | **OPERATIONAL** | `merchant-control-plane.tsx` (594): listagem, API keys, revogação |
| Páginas operacionais (`[module]`: onboarding, stores, transactions, ledger, settlements, payouts, users, audit, system, risk) | **OPERATIONAL** | `operational-page.tsx` (475) com `adminFetch` aos endpoints reais; ações de payout confirm/reject |
| Página dinâmica `apps/admin/app/(control)/[module]/page.tsx` | **OPERATIONAL** | Rota dinâmica válida com fallback a placeholder para módulos em fundação |

> Nota de auditoria: o nome da pasta dinâmica `[module]` pode aparecer distorcido em alguns terminais como `odule]` — é artefacto de renderização ANSI de `[m`, **não** um defeito do repositório. Verificado por leitura binária direta e parse YAML/Next válidos.

---

## 5. Scan de segredos (secção 27 da missão)

**Resultado: nenhum segredo real no working tree nem em nenhum commit do histórico (142 commits, 570 blobs únicos).**

Detalhe dos únicos padrões detetados (valores nunca impressos, conforme exigido):

| Onde | O quê | Avaliação |
|---|---|---|
| `.github/workflows/admin-quality.yml` (L29), `src/lib/client-session.ts` (L11) + blobs de histórico | `sb_publishable_…` (46 chars, fingerprint `9f0ac4695e20`) — chave **publishable/anon** do projeto Supabase `aakdyumavlzgyklbrsrw` | Chave de publicação, projetada para ser pública. **Não é segredo.** Porém: identifica o projeto Supabase **partilhado** Atlas — relevante para a independência (secção 6), não para segurança |
| `src/app/docs/ai-setup/page.tsx` (L10) + blobs | Literal `Bearer process.env.PIXBRASIL_API_KEY` | Falso positivo — instrução textual de integração, não um token |
| Commit inicial `11be9b2` (removido em `c937cc9`) | Ficheiro `.env` com `DATABASE_URL` = caminho local `file:./...custom.db` | **Sem credenciais** (sem host/user/password); ficheiro de desenvolvimento removido no hardening de produção |

Não foram encontrados: service-role keys Supabase, PATs GitHub, URLs Postgres com credenciais, chaves privadas PEM, tokens Telegram, chaves merchant `pix_`, chaves AWS/Google/Stripe em qualquer blob da história.

**Recomendação pendente (fora do repositório):** o token GitHub PAT do responsável foi exposto em conversação anterior (não no repositório) — manter a recomendação de **revogação imediata** na conta GitHub, caso ainda não tenha ocorrido. Nenhum segredo do PiXBrasil depende desse token.

`gitignore` correto: `.env*` (exceto `.env.example`), `.vercel`, `*.pem`, logs — confirmado.

---

## 6. Independência do projeto (secção 2 da missão) — BLOQUEIO CRÍTICO

### 6.1 Constatação

A missão exige independência absoluta: base de dados, autenticação, vault, contas de providers, ledger, wallets, settlement engine, APIs, IA, observabilidade e backoffice **dedicados** ao PiXBrasil, sem partilha de dados ou contas financeiras com outros produtos.

O estado atual viola diretamente esta exigência:

| Exigência (missão §2) | Estado real | Evidência |
|---|---|---|
| Base de dados dedicada | **VIOLADO** | Projeto Supabase físico único `aakdyumavlzgyklbrsrw` (referenciado em `db/core/README.md` L3, `services/api/.env.example` L15, workflows CI). `db/core/README.md` descreve-o como núcleo partilhado: "AtlasWallet é tratado como um produto futuro **sobre este core partilhado**" |
| Wallets/Balances/Ledger próprios | **VIOLADO** | `financial-core.service.ts` escreve em `public.wallets`, `public.wallet_balances`, `public.ledger_transactions`, `public.ledger_entries`, `public.ledger_accounts`, `public.transactions`, `public.assets`, `public.accounts` — todos do Atlas (L201-324, L865-903) |
| Registry de providers próprio | **VIOLADO** | `pixbrasil.gateway_connections.provider_id → public.providers(id)` (FK em `db/pixbrasil/001_foundation.sql` L41) e `public.provider_capabilities` |
| Vault de credenciais dedicado | **VIOLADO (partilhado)** | Credenciais lidas de `vault.decrypted_secrets` do mesmo projeto Supabase partilhado (`payment-live-execution.service.ts` L54-56; `docs/architecture/provider-library-and-vault.md`) |
| Control plane próprio | **VIOLADO** | RBAC/admin/aprovações/payout_requests em `controlplane.*` do mesmo projeto (`db/core/001`); `docs/architecture/README.md` L7: "o **core Atlas partilhado** permanece a fonte de verdade para identidade, contas, ativos, wallets, saldos, ledger, transações genéricas **e o registry partilhado de providers**" |
| Isolamento de dados entre merchants | **CUMPRIDO** | Isolamento por merchant/account implementado em todas as queries (grants por API key, `merchant_id` em todas as leituras) |

### 6.2 Avaliação

O Atlas Financial Core **não é apenas uma designação interna** — é uma dependência efetiva e partilhada, conforme pedido expresso na missão para investigar. Os quatro schemas lógicos (`auth`, `public`, `pixbrasil`, `controlplane`) residem no **mesmo projeto físico**, e a documentação de arquitetura assume explicitamente que outros produtos (AtlasWallet) o usarão.

**Classificação: EXTERNAL DEPENDENCY / bloqueio de conformidade com §2.** Não é possível declarar a missão concluída sem resolver a separação (migração para projeto Supabase dedicado + reposicionamento de schemas do core financeiro sob propriedade exclusiva do PiXBrasil), trabalho que exige plano de migração de dados e janela coordenada — **requer decisão do responsável** antes da execução (a missão reserva autorização humana para "alterações destrutivas" e alterações de titularidade; a migração em si pode ser preparada com nova infraestrutura sem tocar na existente).

### 6.3 O que já está correto (preservar)

- Todas as tabelas de domínio de produto (merchants, stores, payment_intents, routing, attempts, webhook inbox, settlements, API keys, merchant webhooks) já vivem em `pixbrasil.*` — o isolamento lógico do produto está correto.
- Credenciais de providers **nunca** ficam em tabelas de produto (só referências Vault).
- Nenhuma API key, conta ou webhook de outro produto é referenciado no código.

---

## 7. Inconsistências documentação ↔ código

| # | Afirmação | Onde | Realidade medida | Severidade |
|---|---|---|---|---|
| I-1 | "Redis/BullMQ" na topologia | `docs/architecture/README.md` L13 | BullMQ **não existe** no código; Redis usado só para health check (`redis.service.ts`); container Redis no compose alimenta apenas isso | Baixa (docs) |
| I-2 | "MisticPay: D0 route" | `README.md` L17 | Motor de release suporta `release_class D0/D1/CUSTOM` (`db/pixbrasil/003`), mas **nenhuma evidência** de homologação/comercial do D0 MisticPay; o adaptador não declara liquidação | Média — ver §9 da missão: D0 exige elegibilidade e homologação |
| I-3 | OpenAPI 3.1 coerente | Missão §14 | Emitida em **3.0.3**; endpoints coerentes com controllers | Baixa |
| I-4 | "Payment lifecycle … Wallet BRL" | `README.md` L15 | Confirmado verdadeiro ponta a ponta | — |
| I-5 | "Automated payouts: planned next-stage" | `README.md` L20 | Confirmado: `payout_mode=TELEGRAM_MANUAL`, `automaticExecution=false` (`db/pixbrasil/009`) | — |
| I-6 | Versões do stack | `README.md` L23-28 | Confirmado: Next 16.3.5, React 19.2.3, NestJS 12.0.3, TS 5.9, Playwright 1.63 | — |
| I-7 | Rascunho `db/pixbrasil/drafts/003_account_tiers_liquid.sql` | drafts | **Não aplicado** — tiers Liquid em rascunho | Baixa |

---

## 8. Estado operacional real (produção)

Evidência de `db/pixbrasil/009_production_activation.sql` + código:

- `routing_enforcement` = **true** (scope `ENFORCED_POLICIES_ONLY`) — execução PIX live **ativa** para políticas ENFORCED.
- Políticas do merchant **Novidades.Store** (lojas `SIGNUM`, `AUTOHUB360`, `MYPETS-LOJA`, `MYPETS-ONG`, `SAUDAVEL-LOJA`) = **ENFORCED**; restantes políticas permanecem SHADOW.
- `manual_payouts` = true, modo `TELEGRAM_MANUAL` (fundos reservados na Wallet BRL, liquidação por Operações com aprovação admin `confirm`/`reject`).
- `manual_ledger_adjustments` e `provider_auto_webhook_registration` = **false** (desativados por defeito — conforme hardening).
- Auditoria da ativação registada em `public.audit_logs` (atores, antes/depois, stores).
- Última release de produção documentada: `ops/production-release.txt` → `v0.6.1-prod-hardening` (base `d1c99ee`).

**Interpretação:** a plataforma opera em produção de baixo volume (um merchant piloto) com processamento PIX real dependente das credenciais Vault ativas. Qualquer trabalho futuro de independência deve tratar este estado (janela de migração + continuidade de cobrança).

---

## 9. Testes verificados

| Frente | Estado |
|---|---|
| Unit backend (9 specs: admin-auth, financial-core, payment-live-execution, payments.service, provider-execution, provider-adapters, routing-engine, webhooks, merchant-webhooks) | **OPERATIONAL** — cobrem assinatura HMAC, recovery ambíguo, cálculo de taxas, idempotência |
| E2E Playwright (2 ficheiros: `landing.spec.ts`, `client-dashboard.spec.ts`) | **PARTIAL** — cobertura de superfície limitada; a missão §28 exige navegação completa de todas as páginas públicas/privadas em 5 resoluções — **não cumprido** |
| CI (3 workflows: web, api, admin com typecheck/lint/build/test) | **OPERATIONAL** (gates a `main`) |
| Testes financeiros sintéticos da missão §28 (webhooks fora de ordem, duplicados, saldo insuficiente, saques concorrentes, conversão DePix/BRL…) | **PARTIAL** — parte existe em specs; conversão DePix/BRL e elegibilidade D0 sem cobertura |
| Protocolo de homologação PixGo real (§28) | **NOT IMPLEMENTED** — PixGo não tem sandbox; sem protocolo/montante/procedimento documentado |

---

## 10. Lacunas vs. missão GENESIS 001 (mapa de secções)

| Secção da missão | Estado | Notas |
|---|---|---|
| 1 Repositório/infra | **PARCIAL** | Repo ok; Vercel sem configuração versionada no repo (`vercel.json` ausente — linkage GitHub↔Vercel não verificável do repo) |
| 2 Independência | **NÃO CUMPRIDA** | Ver secção 6 — bloqueio crítico |
| 3 Auditoria integral | **CUMPRIDA** por este documento | Classificação completa com evidência |
| 4 Visão comercial | PARCIAL | Personal/Business existem; tiers publicáveis configuráveis existem (fee/release profiles) |
| 5 Documentação PixGo | **NÃO ENTREGUE** | `docs/providers/PIXGO-COMPLETE-INTEGRATION.md` não existe |
| 6 Multiprovider | **OPERATIONAL** | Adaptadores + capability matrix reais; endpoints de saque/liquidação/reembolso não inferidos (correto) |
| 7 Routing engine | **OPERATIONAL** | Ver matriz secção 3; falta simulação/versionamento admin de políticas |
| 8 Tiers | PARCIAL | Estrutura DB existe (fee/release/route cost profiles, rascunho tiers Liquid) |
| 9 D+1/D0 | PARCIAL | Motor de release real; cadeia DePix→BRL e elegibilidade D0 sem implementação/verificação |
| 10 Financial core/ledger | **OPERATIONAL** (dependência Atlas) | Partidas dobradas reais, montantes em `numeric` BRL, imutabilidade via fluxo compensatório |
| 11 Wallet/extrato | **OPERATIONAL** | Portal Business com Wallet BRL e extrato; exportação CSV não evidenciada |
| 12 Saques/payouts | **OPERATIONAL** | Fluxo manual com estados, reserva, aprovação, Telegram; dupla aprovação/segregação completa pendente |
| 13 Checkout/links | **NOT IMPLEMENTED** | Sem checkout público por cobrança |
| 14 API pública/dev experience | **PARTIAL** | API real + OpenAPI 3.0.3; Postman/sandbox/área developers completa pendentes |
| 15 Webhooks/reconciliação | **OPERATIONAL/PARTIAL** | Recebidos/enviados reais; jobs de reconciliação persistentes não evidenciados |
| 16 Master admin | **OPERATIONAL** | Control plane completo |
| 17/18 AI stack | **NOT IMPLEMENTED** | — |
| 19-25 Brand/design/motion/landing/login/dashboard | PARCIAL | UI existente de qualidade; sistema de design/tokens/motion formal pendente |
| 26 DB/infra | PARCIAL | Migrations versionadas ok; projeto partilhado (§6) |
| 27 Segurança | **CUMPRIDA no scan**; MFA/RBAC/tenant isolation/RLS confirmados; CSP/headers no `next.config.ts`; matriz de conformidade LGPD/BCB **não entregue** |
| 28 Testes | PARCIAL | Ver secção 9 |
| 29 Deployment | PARCIAL | VPS Docker+Caddy operacional; Vercel sem config no repo |
| 30-32 Docs/diagramas/relatório final | **NOT IMPLEMENTED** (este doc inicia o conjunto) | ~20 docs + 28 diagramas Mermaid exigidos |
| 33 Autonomia | Em curso | — |
| 34 Critérios de conclusão | **NÃO cumpridos ainda** (independência, AI, docs, homologação) | — |

---

## 11. Priorização de remediação (recomendação)

1. **P0 — Independência (secção 2):** desenhar e aprovar plano de migração para projeto Supabase dedicado (novo projeto, schemas `pixbrasil_*` proprietários para contas/wallets/ledger/providers/vault), com janela coordenada ao merchant piloto ativo. Bloqueio para declaração de conclusão.
2. **P0 — Continuidade operacional:** enquanto a independência não é resolvida, preservar o estado ENFORCED ativo e o runbook de payout manual.
3. **P1 — Docs obrigatórias (§30):** `PIXGO-COMPLETE-INTEGRATION.md` (com verificação atual do contrato público), `ARCHITECTURE.md`, `SECURITY-MODEL.md`, `COMPLIANCE-GAPS.md` (matriz LGPD/BCB/PLD-FT), restantes.
4. **P1 — Consistência documental:** remover claim BullMQ (ou implementar BullMQ real), qualificar claim D0 MisticPay como condicionado a homologação, subir OpenAPI para 3.1.
5. **P1 — Reconciliação persistente (§15):** jobs de verificação de cobranças pendentes/ambíguas e relatórios de divergência.
6. **P2 — Checkout público/links (§13), Developer Center completo (§14), AI stack desativada por defeito (§17/18: guia contextual funcional sem gateway).**
7. **P2 — Cobertura de testes (§28):** suíte financeira sintética completa + navegação Playwright multi-resolução.

---

## 12. Apêndice — inventário essencial

- **API NestJS:** `services/api/src/main.ts` (bootstrap, CORS admin-origins, prefixo `/api`), `app.module.ts` (9 módulos importados), `config/runtime-env.ts` (asserção de configuração estrita em produção).
- **Rotas merchant S2S:** `POST /api/v1/payments/charge`, `GET /api/v1/payments/{id}`, `POST /api/v1/webhook-endpoints` (+`test`/`revoke`).
- **Webhooks de provider:** `POST /api/v1/webhooks/pixgo|misticpay` (públicos, verificados por assinatura/S2S).
- **Admin API:** `/api/v1/admin/**` (guard AAL2+RBAC).
- **Portal API (backend):** `/api/v1/me/**` (session, overview, developer, terminal, payouts).
- **DB:** `db/core/001-005` (Atlas/controlplane), `db/pixbrasil/001-010` (produto), `drafts/003`.
- **Infra:** `infra/vps/` (docker-compose endurecido: read-only, no-new-privileges, healthcheck, user 10001; Caddy `api.pixbrasil.org`; preflight), `ops/` (deploy-api-prod.sh com gate de branch main + clean tree; verify-api-route-map.sh).
- **Segurança aplicacional verificada:** CSP + HSTS + COOP/CORP no `next.config.ts`; cookies `__Host-`; API keys hasheadas; RLS ativa nas tabelas financeiras (migrations); Vault para credenciais; SSRF guard nos merchant webhooks; HMAC timing-safe nos dois sentidos; idempotência em payments/payouts.

Fim do documento de auditoria. Este documento foi produzido integralmente a partir de leitura direta do código e do histórico do repositório, sem declarações não verificáveis. As classificações acima constituem a linha de base oficial do estado atual para o restante da missão GENESIS 001.
