# PiXBrasil.org

PiXBrasil is a financial orchestration platform for Pix. The GenesisAlpha release is being prepared as a clean installation for Brazil with a dedicated Supabase project.

## Product surfaces
- Public website and Merchant Documentation
- Authenticated Client Portal for Personal and Business accounts
- Business financial dashboard with Wallet BRL, Stores, releases and payouts
- Admin Control Plane at `admin.pixbrasil.org`
- Merchant/API runtime at `api.pixbrasil.org`
- Dedicated PiXBrasil Supabase/PostgreSQL and Vault

## Deployment

- Source: [GenesisAlpha/pixbrasil-platform](https://github.com/GenesisAlpha/pixbrasil-platform).
- Vercel team: `orbia7`. Public site and portal use the root app. Admin uses `apps/admin`.
- The API targets the VPS shared with XPAY.EXPERT. Follow the [backend implementation plan](docs/VPS-BACKEND-IMPLEMENTATION.md) for database bootstrap, VPS rollout and verification.
- Initial financial route: PixGo with D+1 delivery in DePix after provider and settlement validation. MisticPay and payouts require separate validation.
- [Current-state audit](docs/CURRENT-STATE-AUDIT.md) records the historical implementation and rollout evidence.

## Stack
- Next.js 16 / React 19 / TypeScript
- NestJS 12 / Node.js 22
- PostgreSQL 17 / Supabase
- Redis
- Vercel for public/admin frontends
- Docker + Caddy for API runtime

## Security model
- Admin: Supabase Auth + AAL2 MFA + database RBAC
- Client Portal: Supabase identity with HttpOnly same-origin session cookies
- Merchant S2S: SHA-256 API-key hashes + per-Store grants
- Financial/admin tables: backend-only, RLS enabled, no direct anon/authenticated grants
- Provider credentials: Supabase Vault
- Provider webhooks: verified before payment state transitions
- Merchant webhooks: HMAC signed
- Idempotent payments, payouts and accounting writes
- Immutable ledger entries and materialized wallet balances

## Quality gates

```bash
npm run typecheck
npm run lint
npm run build
npm run test:e2e

cd services/api
npm run typecheck
npm run build
npm test

cd ../../apps/admin
npm run typecheck
npm run lint
npm run build
```

## Release discipline
All changes pass CI before merging to `main`. Vercel deploys the public and Admin applications. API changes are rebuilt on the production VPS. Provider execution is enabled only for active ENFORCED Store policies with healthy configured gateways.
