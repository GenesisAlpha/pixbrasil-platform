-- PiXBrasil Clean Autonomous Supabase Baseline (EXEC-001)
-- Target: Fresh Supabase PostgreSQL 17 project (caycwnnuhsvhpcykllhx)
-- Excludes: 002_initial_providers.sql, 005_novidades_pilot.sql, 009_production_activation.sql

CREATE SCHEMA IF NOT EXISTS controlplane;
CREATE SCHEMA IF NOT EXISTS pixbrasil;

-- ============================================================
-- SOURCE: infra\db\000_independent_core_baseline.sql
-- ============================================================
-- PiXBrasil Dedicated Independent Database Baseline (000)
-- Target: Dedicated PiXBrasil PostgreSQL / Supabase project (clean install, NO shared Atlas core).
-- Excludes all historical seeds, Novidades.Store pilot data, and legacy production activations.
-- All tables are backend-only: RLS enabled, zero direct anon/authenticated privileges.

create extension if not exists pgcrypto;

do $$
begin
  if not exists (select 1 from pg_type where typname = 'AccountType' and typnamespace = 'public'::regnamespace) then
    create type public."AccountType" as enum ('INDIVIDUAL', 'BUSINESS');
  end if;
  if not exists (select 1 from pg_type where typname = 'AssetNetwork' and typnamespace = 'public'::regnamespace) then
    create type public."AssetNetwork" as enum ('NONE', 'PIX', 'LIQUID');
  end if;
  if not exists (select 1 from pg_type where typname = 'ProviderType' and typnamespace = 'public'::regnamespace) then
    create type public."ProviderType" as enum ('FIAT', 'CRYPTO', 'HYBRID');
  end if;
  if not exists (select 1 from pg_type where typname = 'ProviderEnvironment' and typnamespace = 'public'::regnamespace) then
    create type public."ProviderEnvironment" as enum ('SANDBOX', 'PRODUCTION');
  end if;
  if not exists (select 1 from pg_type where typname = 'ProviderStatus' and typnamespace = 'public'::regnamespace) then
    create type public."ProviderStatus" as enum ('ACTIVE', 'DEGRADED', 'DISABLED');
  end if;
end $$;

create table if not exists public.users (
  id uuid primary key default gen_random_uuid(),
  auth_user_id uuid not null unique references auth.users(id) on delete restrict,
  email text not null,
  status varchar(24) not null default 'PENDING'
    check (status in ('PENDING', 'ACTIVE', 'SUSPENDED', 'CLOSED')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.pricing_plans (
  id uuid primary key default gen_random_uuid(),
  code varchar(64) not null unique,
  name varchar(160) not null,
  status varchar(24) not null default 'ACTIVE'
    check (status in ('DRAFT', 'ACTIVE', 'ARCHIVED')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.policy_profiles (
  id uuid primary key default gen_random_uuid(),
  code varchar(64) not null unique,
  name varchar(160) not null,
  status varchar(24) not null default 'ACTIVE'
    check (status in ('DRAFT', 'ACTIVE', 'ARCHIVED')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.accounts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.users(id) on delete restrict,
  type public."AccountType" not null default 'INDIVIDUAL',
  status varchar(24) not null default 'PENDING'
    check (status in ('PENDING', 'ACTIVE', 'RESTRICTED', 'SUSPENDED', 'CLOSED')),
  kyc_status varchar(24) not null default 'PENDING'
    check (kyc_status in ('PENDING', 'SUBMITTED', 'APPROVED', 'REJECTED', 'EXPIRED')),
  identity_level varchar(24) not null default 'LEVEL_0',
  country_code char(2) not null default 'BR',
  base_currency char(3) not null default 'BRL',
  pricing_plan_id uuid references public.pricing_plans(id) on delete set null,
  policy_profile_id uuid references public.policy_profiles(id) on delete set null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists accounts_user_idx on public.accounts(user_id);

create table if not exists public.assets (
  id uuid primary key default gen_random_uuid(),
  code varchar(32) not null unique,
  symbol varchar(16) not null,
  name varchar(120) not null,
  type varchar(16) not null check (type in ('FIAT', 'CRYPTO')),
  network public."AssetNetwork" not null default 'NONE',
  decimals smallint not null default 2 check (decimals >= 0 and decimals <= 18),
  status varchar(24) not null default 'ACTIVE'
    check (status in ('ACTIVE', 'PAUSED', 'DISABLED')),
  deposit_enabled boolean not null default false,
  withdraw_enabled boolean not null default false,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.wallets (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts(id) on delete restrict,
  asset_id uuid not null references public.assets(id) on delete restrict,
  status varchar(24) not null default 'ACTIVE'
    check (status in ('ACTIVE', 'FROZEN', 'CLOSED')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (account_id, asset_id)
);

create table if not exists public.wallet_balances (
  id uuid primary key default gen_random_uuid(),
  wallet_id uuid not null unique references public.wallets(id) on delete restrict,
  available numeric(36,18) not null default 0 check (available >= 0),
  pending numeric(36,18) not null default 0 check (pending >= 0),
  reserved numeric(36,18) not null default 0 check (reserved >= 0),
  blocked numeric(36,18) not null default 0 check (blocked >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.providers (
  id uuid primary key default gen_random_uuid(),
  code varchar(64) not null unique,
  name varchar(120) not null,
  type public."ProviderType" not null default 'FIAT',
  environment public."ProviderEnvironment" not null default 'PRODUCTION',
  status public."ProviderStatus" not null default 'DISABLED',
  priority integer not null default 100,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.provider_accounts (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.providers(id) on delete restrict,
  label varchar(160) not null,
  status varchar(24) not null default 'DISABLED'
    check (status in ('ACTIVE', 'DEGRADED', 'DISABLED')),
  external_account_id text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists provider_accounts_provider_idx on public.provider_accounts(provider_id, status);

create table if not exists public.provider_capabilities (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.providers(id) on delete cascade,
  asset_id uuid references public.assets(id) on delete set null,
  code varchar(80) not null,
  enabled boolean not null default true,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists provider_capabilities_provider_idx on public.provider_capabilities(provider_id, code);

create table if not exists public.ledger_accounts (
  id uuid primary key default gen_random_uuid(),
  code varchar(160) not null unique,
  type varchar(32) not null check (type in ('CUSTOMER', 'PROVIDER', 'REVENUE', 'TREASURY')),
  owner_account_id uuid references public.accounts(id) on delete restrict,
  provider_id uuid references public.providers(id) on delete restrict,
  asset_id uuid not null references public.assets(id) on delete restrict,
  name varchar(160) not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.ledger_transactions (
  id uuid primary key default gen_random_uuid(),
  reference varchar(200) not null,
  type varchar(40) not null,
  status varchar(24) not null default 'POSTED',
  idempotency_key varchar(200) not null unique,
  external_reference varchar(200),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  posted_at timestamptz
);

create table if not exists public.ledger_entries (
  id uuid primary key default gen_random_uuid(),
  ledger_transaction_id uuid not null references public.ledger_transactions(id) on delete restrict,
  ledger_account_id uuid not null references public.ledger_accounts(id) on delete restrict,
  asset_id uuid not null references public.assets(id) on delete restrict,
  direction varchar(16) not null check (direction in ('DEBIT', 'CREDIT')),
  amount numeric(36,18) not null check (amount > 0),
  created_at timestamptz not null default now()
);
create index if not exists ledger_entries_tx_idx on public.ledger_entries(ledger_transaction_id);
create index if not exists ledger_entries_account_idx on public.ledger_entries(ledger_account_id, created_at desc);

create table if not exists public.transactions (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts(id) on delete restrict,
  wallet_id uuid references public.wallets(id) on delete restrict,
  ledger_transaction_id uuid references public.ledger_transactions(id) on delete restrict,
  provider_id uuid references public.providers(id) on delete restrict,
  type varchar(40) not null,
  status varchar(24) not null,
  asset_id uuid not null references public.assets(id) on delete restrict,
  amount numeric(36,18) not null check (amount > 0),
  fee_asset_id uuid references public.assets(id) on delete restrict,
  fee_amount numeric(36,18) not null default 0 check (fee_amount >= 0),
  provider_reference varchar(200),
  idempotency_key varchar(200) not null unique,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz
);
create index if not exists transactions_account_created_idx on public.transactions(account_id, created_at desc);

create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_type varchar(32) not null,
  actor_user_id uuid references auth.users(id) on delete set null,
  action varchar(120) not null,
  resource_type varchar(80) not null,
  resource_id text,
  before jsonb,
  after jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists audit_logs_created_idx on public.audit_logs(created_at desc);

-- Minimal canonical assets (all external rails disabled by default until homologated)
insert into public.assets (code, symbol, name, type, network, decimals, status, deposit_enabled, withdraw_enabled)
values
  ('BRL', 'R$', 'Brazilian Real', 'FIAT', 'NONE', 2, 'ACTIVE', false, false),
  ('DEPIX', 'DePix', 'DePix (Liquid Network)', 'CRYPTO', 'LIQUID', 8, 'ACTIVE', false, false)
on conflict (code) do nothing;

-- Strict backend-only security posture
alter table public.users enable row level security;
alter table public.pricing_plans enable row level security;
alter table public.policy_profiles enable row level security;
alter table public.accounts enable row level security;
alter table public.assets enable row level security;
alter table public.wallets enable row level security;
alter table public.wallet_balances enable row level security;
alter table public.providers enable row level security;
alter table public.provider_accounts enable row level security;
alter table public.provider_capabilities enable row level security;
alter table public.ledger_accounts enable row level security;
alter table public.ledger_transactions enable row level security;
alter table public.ledger_entries enable row level security;
alter table public.transactions enable row level security;
alter table public.audit_logs enable row level security;

revoke all on
  public.users,
  public.pricing_plans,
  public.policy_profiles,
  public.accounts,
  public.assets,
  public.wallets,
  public.wallet_balances,
  public.providers,
  public.provider_accounts,
  public.provider_capabilities,
  public.ledger_accounts,
  public.ledger_transactions,
  public.ledger_entries,
  public.transactions,
  public.audit_logs
from anon, authenticated;


-- ============================================================
-- SOURCE: db\pixbrasil\001_foundation.sql
-- ============================================================
-- PiXBrasil product schema V1.
-- Atlas Financial Core remains in public.* and is referenced, not duplicated.
-- This schema is private to trusted backend services; no direct browser grants.

create schema if not exists pixbrasil;

revoke all on schema pixbrasil from anon, authenticated;

create table if not exists pixbrasil.merchants (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null unique references public.accounts(id),
  status text not null default 'PENDING'
    check (status in ('PENDING','ACTIVE','RESTRICTED','SUSPENDED','CLOSED')),
  tier_code varchar(64) not null default 'STANDARD',
  legal_name text,
  trade_name text,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists pixbrasil.stores (
  id uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references pixbrasil.merchants(id) on delete cascade,
  code varchar(80) not null,
  name text not null,
  status text not null default 'DRAFT'
    check (status in ('DRAFT','ACTIVE','SUSPENDED','CLOSED')),
  currency char(3) not null default 'BRL',
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (merchant_id, code)
);

create index if not exists stores_merchant_status_idx
  on pixbrasil.stores(merchant_id, status);

create table if not exists pixbrasil.gateway_connections (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references public.providers(id),
  provider_account_id uuid references public.provider_accounts(id),
  merchant_id uuid references pixbrasil.merchants(id) on delete cascade,
  store_id uuid references pixbrasil.stores(id) on delete cascade,
  alias varchar(100) not null unique,
  environment text not null default 'PRODUCTION'
    check (environment in ('SANDBOX','PRODUCTION')),
  status text not null default 'DISABLED'
    check (status in ('ACTIVE','DEGRADED','DISABLED')),
  vault_secret_id uuid,
  capabilities jsonb not null default '{}'::jsonb,
  limits jsonb not null default '{}'::jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (store_id is null or merchant_id is not null)
);

create index if not exists gateway_connections_provider_status_idx
  on pixbrasil.gateway_connections(provider_id, status);

create index if not exists gateway_connections_scope_idx
  on pixbrasil.gateway_connections(store_id, merchant_id, status);

create table if not exists pixbrasil.routing_policies (
  id uuid primary key default gen_random_uuid(),
  account_id uuid references public.accounts(id) on delete cascade,
  merchant_id uuid references pixbrasil.merchants(id) on delete cascade,
  store_id uuid references pixbrasil.stores(id) on delete cascade,
  name text not null,
  payment_method varchar(32) not null default 'PIX',
  currency char(3) not null default 'BRL',
  strategy text not null
    check (strategy in ('PRIORITY_FAILOVER','WEIGHTED','VOLUME_SPLIT','HEALTH_AWARE','COST_AWARE','RULES')),
  activation_mode text not null default 'SHADOW'
    check (activation_mode in ('SHADOW','ENFORCED')),
  status text not null default 'ACTIVE'
    check (status in ('ACTIVE','PAUSED','ARCHIVED')),
  account_tiers text[] not null default '{}'::text[],
  priority integer not null default 100,
  version integer not null default 1 check (version > 0),
  config jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (store_id is null or merchant_id is not null)
);

create index if not exists routing_policies_scope_idx
  on pixbrasil.routing_policies(
    store_id,
    merchant_id,
    account_id,
    payment_method,
    currency,
    status,
    priority
  );

create table if not exists pixbrasil.routing_routes (
  id uuid primary key default gen_random_uuid(),
  policy_id uuid not null references pixbrasil.routing_policies(id) on delete cascade,
  gateway_connection_id uuid not null references pixbrasil.gateway_connections(id),
  priority integer not null default 100,
  weight numeric(8,4) not null default 1 check (weight > 0),
  min_amount numeric(18,2),
  max_amount numeric(18,2),
  allowed_account_tiers text[] not null default '{}'::text[],
  daily_volume_cap numeric(18,2),
  monthly_volume_cap numeric(18,2),
  health_required boolean not null default true,
  max_error_rate numeric(8,4),
  max_p95_latency_ms integer,
  cost_bps numeric(10,4),
  conditions jsonb not null default '{}'::jsonb,
  enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(policy_id, gateway_connection_id),
  check (min_amount is null or min_amount >= 0),
  check (max_amount is null or max_amount >= 0),
  check (min_amount is null or max_amount is null or min_amount <= max_amount),
  check (daily_volume_cap is null or daily_volume_cap >= 0),
  check (monthly_volume_cap is null or monthly_volume_cap >= 0),
  check (max_error_rate is null or (max_error_rate >= 0 and max_error_rate <= 1)),
  check (max_p95_latency_ms is null or max_p95_latency_ms > 0),
  check (cost_bps is null or cost_bps >= 0)
);

create index if not exists routing_routes_policy_enabled_idx
  on pixbrasil.routing_routes(policy_id, enabled, priority);

create table if not exists pixbrasil.routing_volume_buckets (
  id uuid primary key default gen_random_uuid(),
  gateway_connection_id uuid not null references pixbrasil.gateway_connections(id) on delete cascade,
  period_type text not null check (period_type in ('DAILY','MONTHLY')),
  period_start date not null,
  currency char(3) not null default 'BRL',
  assigned_amount numeric(18,2) not null default 0 check (assigned_amount >= 0),
  successful_amount numeric(18,2) not null default 0 check (successful_amount >= 0),
  assigned_count bigint not null default 0 check (assigned_count >= 0),
  successful_count bigint not null default 0 check (successful_count >= 0),
  updated_at timestamptz not null default now(),
  unique(gateway_connection_id, period_type, period_start, currency)
);

create index if not exists routing_volume_period_idx
  on pixbrasil.routing_volume_buckets(period_type, period_start, currency);

create table if not exists pixbrasil.payment_intents (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts(id),
  merchant_id uuid references pixbrasil.merchants(id),
  store_id uuid references pixbrasil.stores(id),
  external_reference varchar(160),
  idempotency_key varchar(200) not null,
  payment_method varchar(32) not null default 'PIX',
  amount numeric(18,2) not null check (amount > 0),
  currency char(3) not null default 'BRL',
  status text not null default 'CREATED'
    check (status in (
      'CREATED','ROUTING','PROVIDER_PENDING','PENDING_PAYMENT',
      'SUCCEEDED','FAILED','CANCELED','RECONCILIATION_REQUIRED'
    )),
  selected_connection_id uuid references pixbrasil.gateway_connections(id),
  customer_snapshot jsonb not null default '{}'::jsonb,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  completed_at timestamptz,
  unique(account_id, idempotency_key)
);

create index if not exists payment_intents_status_created_idx
  on pixbrasil.payment_intents(status, created_at desc);

create index if not exists payment_intents_merchant_created_idx
  on pixbrasil.payment_intents(merchant_id, created_at desc);

create index if not exists payment_intents_store_created_idx
  on pixbrasil.payment_intents(store_id, created_at desc);

create index if not exists payment_intents_external_reference_idx
  on pixbrasil.payment_intents(external_reference)
  where external_reference is not null;

create table if not exists pixbrasil.routing_decisions (
  id uuid primary key default gen_random_uuid(),
  payment_intent_id uuid not null references pixbrasil.payment_intents(id) on delete cascade,
  policy_id uuid references pixbrasil.routing_policies(id),
  policy_version integer,
  strategy text not null,
  selected_connection_id uuid references pixbrasil.gateway_connections(id),
  sticky_key varchar(200) not null,
  eligible_candidates jsonb not null default '[]'::jsonb,
  rejected_candidates jsonb not null default '[]'::jsonb,
  evidence jsonb not null default '{}'::jsonb,
  outcome text not null default 'SELECTED'
    check (outcome in ('SELECTED','NO_ROUTE','SHADOW_ONLY')),
  created_at timestamptz not null default now()
);

create index if not exists routing_decisions_payment_idx
  on pixbrasil.routing_decisions(payment_intent_id, created_at desc);

create index if not exists routing_decisions_connection_idx
  on pixbrasil.routing_decisions(selected_connection_id, created_at desc);

create table if not exists pixbrasil.provider_attempts (
  id uuid primary key default gen_random_uuid(),
  payment_intent_id uuid not null references pixbrasil.payment_intents(id) on delete cascade,
  routing_decision_id uuid references pixbrasil.routing_decisions(id),
  gateway_connection_id uuid not null references pixbrasil.gateway_connections(id),
  attempt_no integer not null check (attempt_no > 0),
  status text not null
    check (status in ('STARTED','CREATED','REJECTED','UNAVAILABLE','AMBIGUOUS','RECOVERED','FAILED')),
  provider_payment_id text,
  provider_reference text,
  error_category text,
  retriable boolean not null default false,
  ambiguous boolean not null default false,
  request_fingerprint text,
  response_metadata jsonb not null default '{}'::jsonb,
  started_at timestamptz not null default now(),
  completed_at timestamptz,
  unique(payment_intent_id, attempt_no)
);

create index if not exists provider_attempts_connection_status_idx
  on pixbrasil.provider_attempts(gateway_connection_id, status, started_at desc);

create index if not exists provider_attempts_provider_payment_idx
  on pixbrasil.provider_attempts(provider_payment_id)
  where provider_payment_id is not null;

create table if not exists pixbrasil.provider_health_snapshots (
  id uuid primary key default gen_random_uuid(),
  gateway_connection_id uuid not null references pixbrasil.gateway_connections(id) on delete cascade,
  status text not null check (status in ('HEALTHY','DEGRADED','DOWN','UNKNOWN')),
  sample_window_seconds integer not null default 300 check (sample_window_seconds > 0),
  attempts integer not null default 0 check (attempts >= 0),
  successes integer not null default 0 check (successes >= 0),
  failures integer not null default 0 check (failures >= 0),
  success_rate numeric(8,4)
    check (success_rate is null or (success_rate >= 0 and success_rate <= 1)),
  p95_latency_ms integer check (p95_latency_ms is null or p95_latency_ms >= 0),
  detail jsonb not null default '{}'::jsonb,
  captured_at timestamptz not null default now()
);

create index if not exists provider_health_connection_time_idx
  on pixbrasil.provider_health_snapshots(gateway_connection_id, captured_at desc);

create table if not exists pixbrasil.provider_webhook_events (
  id uuid primary key default gen_random_uuid(),
  gateway_connection_id uuid references pixbrasil.gateway_connections(id),
  provider_event_key text not null,
  event_type text,
  status text not null default 'RECEIVED'
    check (status in ('RECEIVED','PROCESSING','PROCESSED','FAILED','IGNORED')),
  payload_hash text not null,
  payload jsonb not null,
  received_at timestamptz not null default now(),
  processed_at timestamptz,
  unique(gateway_connection_id, provider_event_key)
);

create index if not exists provider_webhook_status_received_idx
  on pixbrasil.provider_webhook_events(status, received_at);

create table if not exists pixbrasil.settlements (
  id uuid primary key default gen_random_uuid(),
  payment_intent_id uuid not null unique references pixbrasil.payment_intents(id),
  gross_brl numeric(18,2) not null check (gross_brl >= 0),
  provider_fee_brl numeric(18,2) not null default 0 check (provider_fee_brl >= 0),
  platform_fee_brl numeric(18,2) not null default 0 check (platform_fee_brl >= 0),
  net_brl numeric(18,2) not null check (net_brl >= 0),
  settlement_asset varchar(32),
  settlement_network varchar(32),
  settlement_amount numeric(36,18)
    check (settlement_amount is null or settlement_amount >= 0),
  status text not null default 'PENDING'
    check (status in (
      'PENDING','CONVERSION_PENDING','ONCHAIN_PENDING','ONCHAIN_CONFIRMED',
      'RESERVED','AVAILABLE','FAILED','REVERSED'
    )),
  available_at timestamptz,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists settlements_status_available_idx
  on pixbrasil.settlements(status, available_at);

alter table pixbrasil.merchants enable row level security;
alter table pixbrasil.stores enable row level security;
alter table pixbrasil.gateway_connections enable row level security;
alter table pixbrasil.routing_policies enable row level security;
alter table pixbrasil.routing_routes enable row level security;
alter table pixbrasil.routing_volume_buckets enable row level security;
alter table pixbrasil.payment_intents enable row level security;
alter table pixbrasil.routing_decisions enable row level security;
alter table pixbrasil.provider_attempts enable row level security;
alter table pixbrasil.provider_health_snapshots enable row level security;
alter table pixbrasil.provider_webhook_events enable row level security;
alter table pixbrasil.settlements enable row level security;

revoke all on all tables in schema pixbrasil from anon, authenticated;

comment on schema pixbrasil is
  'Private PiXBrasil product domain. Not intended for direct browser Data API access.';

comment on column pixbrasil.gateway_connections.vault_secret_id is
  'Reference to encrypted provider credentials in Supabase Vault. Never return decrypted secret through application APIs.';


-- ============================================================
-- SOURCE: db\core\001_controlplane_admin_core_v1.sql
-- ============================================================
-- Applied to Supabase migration history as controlplane_admin_core_v1.
-- Private backend-only Control Plane + PiXBrasil commercial/tier foundation.

CREATE SCHEMA IF NOT EXISTS controlplane;
REVOKE ALL ON SCHEMA controlplane FROM anon, authenticated;

CREATE TABLE IF NOT EXISTS public.account_products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
  product_code varchar(32) NOT NULL,
  status varchar(24) NOT NULL DEFAULT 'ACTIVE'
    CHECK (status IN ('PENDING','ACTIVE','SUSPENDED','CLOSED')),
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(account_id, product_code)
);
CREATE INDEX IF NOT EXISTS account_products_product_status_idx
  ON public.account_products(product_code, status);

CREATE TABLE IF NOT EXISTS pixbrasil.account_tiers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code varchar(64) NOT NULL UNIQUE,
  label varchar(120) NOT NULL,
  account_type public."AccountType",
  priority integer NOT NULL DEFAULT 100,
  active boolean NOT NULL DEFAULT true,
  routing_metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  commercial_metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS pixbrasil.account_tier_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
  tier_id uuid NOT NULL REFERENCES pixbrasil.account_tiers(id) ON DELETE RESTRICT,
  effective_from timestamptz NOT NULL DEFAULT now(),
  effective_to timestamptz,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (effective_to IS NULL OR effective_to > effective_from)
);
CREATE INDEX IF NOT EXISTS account_tier_assignment_lookup_idx
  ON pixbrasil.account_tier_assignments(account_id, effective_from DESC, effective_to);
CREATE INDEX IF NOT EXISTS account_tier_assignment_tier_idx
  ON pixbrasil.account_tier_assignments(tier_id, effective_from DESC);

CREATE TABLE IF NOT EXISTS pixbrasil.fee_profiles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code varchar(80) NOT NULL UNIQUE,
  name varchar(160) NOT NULL,
  scope_type varchar(24) NOT NULL DEFAULT 'GLOBAL'
    CHECK (scope_type IN ('GLOBAL','ACCOUNT_TIER','ACCOUNT','MERCHANT','STORE')),
  account_id uuid REFERENCES public.accounts(id) ON DELETE CASCADE,
  merchant_id uuid REFERENCES pixbrasil.merchants(id) ON DELETE CASCADE,
  store_id uuid REFERENCES pixbrasil.stores(id) ON DELETE CASCADE,
  account_tier_code varchar(64),
  currency char(3) NOT NULL DEFAULT 'BRL',
  priority integer NOT NULL DEFAULT 100,
  status varchar(20) NOT NULL DEFAULT 'DRAFT'
    CHECK (status IN ('DRAFT','ACTIVE','PAUSED','ARCHIVED')),
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (store_id IS NULL OR merchant_id IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS fee_profiles_scope_idx
  ON pixbrasil.fee_profiles(scope_type, status, priority);
CREATE INDEX IF NOT EXISTS fee_profiles_account_idx
  ON pixbrasil.fee_profiles(account_id) WHERE account_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS fee_profiles_merchant_idx
  ON pixbrasil.fee_profiles(merchant_id) WHERE merchant_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS fee_profiles_store_idx
  ON pixbrasil.fee_profiles(store_id) WHERE store_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS fee_profiles_tier_idx
  ON pixbrasil.fee_profiles(account_tier_code) WHERE account_tier_code IS NOT NULL;

CREATE TABLE IF NOT EXISTS pixbrasil.fee_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  fee_profile_id uuid NOT NULL REFERENCES pixbrasil.fee_profiles(id) ON DELETE CASCADE,
  payment_method varchar(32) NOT NULL DEFAULT 'PIX',
  transaction_type varchar(32) NOT NULL DEFAULT 'PAYMENT',
  fee_bps numeric(10,4) NOT NULL DEFAULT 0 CHECK (fee_bps >= 0),
  fixed_fee_brl numeric(18,2) NOT NULL DEFAULT 0 CHECK (fixed_fee_brl >= 0),
  min_fee_brl numeric(18,2) CHECK (min_fee_brl IS NULL OR min_fee_brl >= 0),
  max_fee_brl numeric(18,2) CHECK (max_fee_brl IS NULL OR max_fee_brl >= 0),
  settlement_delay_days integer NOT NULL DEFAULT 0 CHECK (settlement_delay_days >= 0),
  effective_from timestamptz NOT NULL DEFAULT now(),
  effective_to timestamptz,
  enabled boolean NOT NULL DEFAULT true,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (effective_to IS NULL OR effective_to > effective_from),
  CHECK (min_fee_brl IS NULL OR max_fee_brl IS NULL OR min_fee_brl <= max_fee_brl)
);
CREATE INDEX IF NOT EXISTS fee_rules_profile_active_idx
  ON pixbrasil.fee_rules(fee_profile_id, enabled, effective_from DESC);

CREATE TABLE IF NOT EXISTS controlplane.admin_users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  auth_user_id uuid NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE RESTRICT,
  display_name varchar(160),
  status varchar(20) NOT NULL DEFAULT 'ACTIVE'
    CHECK (status IN ('INVITED','ACTIVE','SUSPENDED','DISABLED')),
  require_mfa boolean NOT NULL DEFAULT true,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  last_seen_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS controlplane.roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code varchar(64) NOT NULL UNIQUE,
  name varchar(120) NOT NULL,
  description text,
  builtin boolean NOT NULL DEFAULT true,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS controlplane.permissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code varchar(96) NOT NULL UNIQUE,
  domain varchar(48) NOT NULL,
  description text,
  sensitivity varchar(16) NOT NULL DEFAULT 'NORMAL'
    CHECK (sensitivity IN ('NORMAL','SENSITIVE','CRITICAL')),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS controlplane.admin_user_roles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_user_id uuid NOT NULL REFERENCES controlplane.admin_users(id) ON DELETE CASCADE,
  role_id uuid NOT NULL REFERENCES controlplane.roles(id) ON DELETE RESTRICT,
  granted_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  granted_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  UNIQUE(admin_user_id, role_id),
  CHECK (expires_at IS NULL OR expires_at > granted_at)
);
CREATE INDEX IF NOT EXISTS admin_user_roles_role_idx
  ON controlplane.admin_user_roles(role_id, expires_at);

CREATE TABLE IF NOT EXISTS controlplane.role_permissions (
  role_id uuid NOT NULL REFERENCES controlplane.roles(id) ON DELETE CASCADE,
  permission_id uuid NOT NULL REFERENCES controlplane.permissions(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY(role_id, permission_id)
);
CREATE INDEX IF NOT EXISTS role_permissions_permission_idx
  ON controlplane.role_permissions(permission_id);

CREATE TABLE IF NOT EXISTS controlplane.approval_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  action_code varchar(96) NOT NULL,
  resource_type varchar(80) NOT NULL,
  resource_id varchar(160),
  requested_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  status varchar(24) NOT NULL DEFAULT 'PENDING'
    CHECK (status IN ('PENDING','APPROVED','REJECTED','CANCELED','EXPIRED','EXECUTED','FAILED')),
  required_approvals smallint NOT NULL DEFAULT 1 CHECK (required_approvals > 0),
  min_aal varchar(8) NOT NULL DEFAULT 'aal2' CHECK (min_aal IN ('aal1','aal2')),
  maker_checker_required boolean NOT NULL DEFAULT true,
  reason text NOT NULL,
  payload jsonb NOT NULL DEFAULT '{}'::jsonb,
  expires_at timestamptz,
  approved_at timestamptz,
  executed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS approval_requests_status_created_idx
  ON controlplane.approval_requests(status, created_at DESC);
CREATE INDEX IF NOT EXISTS approval_requests_requester_idx
  ON controlplane.approval_requests(requested_by, created_at DESC);

CREATE TABLE IF NOT EXISTS controlplane.approval_actions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  approval_request_id uuid NOT NULL REFERENCES controlplane.approval_requests(id) ON DELETE CASCADE,
  actor_user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  action varchar(16) NOT NULL CHECK (action IN ('APPROVE','REJECT','CANCEL')),
  aal varchar(8) NOT NULL CHECK (aal IN ('aal1','aal2')),
  session_id uuid,
  note text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS approval_actions_request_idx
  ON controlplane.approval_actions(approval_request_id, created_at);
CREATE INDEX IF NOT EXISTS approval_actions_actor_idx
  ON controlplane.approval_actions(actor_user_id, created_at DESC);

CREATE TABLE IF NOT EXISTS controlplane.provider_credential_versions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  provider_account_id uuid NOT NULL REFERENCES public.provider_accounts(id) ON DELETE CASCADE,
  gateway_connection_id uuid REFERENCES pixbrasil.gateway_connections(id) ON DELETE SET NULL,
  vault_secret_id uuid NOT NULL,
  fingerprint varchar(128),
  status varchar(20) NOT NULL DEFAULT 'ACTIVE'
    CHECK (status IN ('ACTIVE','SUPERSEDED','REVOKED','INVALID')),
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  rotated_from_id uuid REFERENCES controlplane.provider_credential_versions(id) ON DELETE SET NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  revoked_at timestamptz
);
CREATE INDEX IF NOT EXISTS provider_credential_versions_account_idx
  ON controlplane.provider_credential_versions(provider_account_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS provider_credential_versions_connection_idx
  ON controlplane.provider_credential_versions(gateway_connection_id)
  WHERE gateway_connection_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS controlplane.provider_webhook_configs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  gateway_connection_id uuid NOT NULL REFERENCES pixbrasil.gateway_connections(id) ON DELETE CASCADE,
  endpoint_url text NOT NULL,
  provider_webhook_id text,
  signing_secret_vault_id uuid,
  status varchar(20) NOT NULL DEFAULT 'PENDING'
    CHECK (status IN ('PENDING','ACTIVE','ERROR','DISABLED')),
  events text[] NOT NULL DEFAULT '{}'::text[],
  auto_managed boolean NOT NULL DEFAULT true,
  last_sync_at timestamptz,
  last_error text,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE(gateway_connection_id, endpoint_url)
);

CREATE TABLE IF NOT EXISTS controlplane.manual_adjustment_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
  wallet_id uuid REFERENCES public.wallets(id) ON DELETE RESTRICT,
  asset_id uuid NOT NULL REFERENCES public.assets(id) ON DELETE RESTRICT,
  original_ledger_transaction_id uuid REFERENCES public.ledger_transactions(id) ON DELETE RESTRICT,
  adjustment_ledger_transaction_id uuid REFERENCES public.ledger_transactions(id) ON DELETE RESTRICT,
  direction varchar(16) NOT NULL CHECK (direction IN ('CREDIT','DEBIT')),
  amount numeric(36,18) NOT NULL CHECK (amount > 0),
  reason text NOT NULL,
  evidence jsonb NOT NULL DEFAULT '{}'::jsonb,
  status varchar(24) NOT NULL DEFAULT 'DRAFT'
    CHECK (status IN ('DRAFT','APPROVAL_REQUIRED','APPROVED','POSTED','REJECTED','CANCELED','FAILED')),
  approval_request_id uuid REFERENCES controlplane.approval_requests(id) ON DELETE RESTRICT,
  requested_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS manual_adjustments_account_status_idx
  ON controlplane.manual_adjustment_requests(account_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS manual_adjustments_approval_idx
  ON controlplane.manual_adjustment_requests(approval_request_id)
  WHERE approval_request_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS controlplane.payout_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
  wallet_id uuid REFERENCES public.wallets(id) ON DELETE RESTRICT,
  asset_id uuid NOT NULL REFERENCES public.assets(id) ON DELETE RESTRICT,
  amount numeric(36,18) NOT NULL CHECK (amount > 0),
  destination_type varchar(32),
  destination_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
  status varchar(24) NOT NULL DEFAULT 'DRAFT'
    CHECK (status IN ('DRAFT','APPROVAL_REQUIRED','APPROVED','PROCESSING','PAID','CONFIRMED','REJECTED','CANCELED','FAILED')),
  approval_request_id uuid REFERENCES controlplane.approval_requests(id) ON DELETE RESTRICT,
  external_reference varchar(200),
  proof_metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  requested_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  approved_at timestamptz,
  paid_at timestamptz,
  confirmed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS payout_requests_account_status_idx
  ON controlplane.payout_requests(account_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS payout_requests_approval_idx
  ON controlplane.payout_requests(approval_request_id)
  WHERE approval_request_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS controlplane.system_settings (
  key varchar(120) PRIMARY KEY,
  value jsonb NOT NULL,
  description text,
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (key !~* '(secret|password|private[_-]?key|api[_-]?key|token|credential)')
);

CREATE TABLE IF NOT EXISTS controlplane.feature_flags (
  key varchar(120) PRIMARY KEY,
  enabled boolean NOT NULL DEFAULT false,
  config jsonb NOT NULL DEFAULT '{}'::jsonb,
  description text,
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS gateway_connections_merchant_id_idx
  ON pixbrasil.gateway_connections(merchant_id) WHERE merchant_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS gateway_connections_provider_account_id_idx
  ON pixbrasil.gateway_connections(provider_account_id) WHERE provider_account_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS payment_intents_selected_connection_id_idx
  ON pixbrasil.payment_intents(selected_connection_id) WHERE selected_connection_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS provider_attempts_routing_decision_id_idx
  ON pixbrasil.provider_attempts(routing_decision_id) WHERE routing_decision_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS routing_decisions_policy_id_idx
  ON pixbrasil.routing_decisions(policy_id) WHERE policy_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS routing_policies_account_id_idx
  ON pixbrasil.routing_policies(account_id) WHERE account_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS routing_policies_merchant_id_idx
  ON pixbrasil.routing_policies(merchant_id) WHERE merchant_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS routing_routes_gateway_connection_id_idx
  ON pixbrasil.routing_routes(gateway_connection_id);

ALTER TABLE public.account_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE pixbrasil.account_tiers ENABLE ROW LEVEL SECURITY;
ALTER TABLE pixbrasil.account_tier_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE pixbrasil.fee_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE pixbrasil.fee_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.admin_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.admin_user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.approval_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.approval_actions ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.provider_credential_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.provider_webhook_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.manual_adjustment_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.payout_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.system_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE controlplane.feature_flags ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON public.account_products FROM anon, authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA pixbrasil FROM anon, authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA controlplane FROM anon, authenticated;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA controlplane FROM anon, authenticated;

INSERT INTO pixbrasil.account_tiers(code,label,account_type,priority,routing_metadata,commercial_metadata)
VALUES
 ('PERSONAL_STANDARD','Personal Standard','INDIVIDUAL',100,'{}','{}'),
 ('PERSONAL_PLUS','Personal Plus','INDIVIDUAL',90,'{}','{}'),
 ('BUSINESS_START','Business Start','BUSINESS',100,'{}','{}'),
 ('BUSINESS_GROWTH','Business Growth','BUSINESS',80,'{}','{}'),
 ('BUSINESS_ENTERPRISE','Business Enterprise','BUSINESS',50,'{}','{}')
ON CONFLICT (code) DO NOTHING;

INSERT INTO controlplane.roles(code,name,description,builtin)
VALUES
 ('SUPER_ADMIN','Super Admin','Full control plane administration.',true),
 ('OPERATIONS_ADMIN','Operations Admin','Operational merchants, stores, providers and routing management.',true),
 ('FINANCE_ADMIN','Finance Admin','Ledger, settlements, payouts and financial approvals.',true),
 ('RISK_ADMIN','Risk Admin','Risk, compliance, limits and restrictions.',true),
 ('SUPPORT_ADMIN','Support Admin','Support and read-oriented operational access.',true),
 ('AUDITOR','Auditor','Read-only audit, financial and configuration visibility.',true),
 ('VIEWER','Viewer','Basic read-only control plane access.',true)
ON CONFLICT (code) DO NOTHING;

INSERT INTO controlplane.permissions(code,domain,description,sensitivity)
VALUES
 ('dashboard.read','dashboard','View operational overview.','NORMAL'),
 ('onboarding.read','onboarding','View onboarding cases.','NORMAL'),
 ('onboarding.approve','onboarding','Approve or reject onboarding.','SENSITIVE'),
 ('merchants.read','merchants','View merchants and stores.','NORMAL'),
 ('merchants.manage','merchants','Create or modify merchants/stores and limits.','SENSITIVE'),
 ('providers.read','providers','View provider library/accounts/health.','NORMAL'),
 ('providers.manage','providers','Create or modify provider accounts/connections.','SENSITIVE'),
 ('providers.credentials.rotate','providers','Create or rotate provider credentials in Vault.','CRITICAL'),
 ('routing.read','routing','View routing policies and decisions.','NORMAL'),
 ('routing.manage','routing','Create and modify routing policies/routes.','SENSITIVE'),
 ('routing.enforce','routing','Promote routing policy to ENFORCED.','CRITICAL'),
 ('transactions.read','transactions','View transactions and provider attempts.','NORMAL'),
 ('transactions.reconcile','transactions','Perform controlled reconciliation actions.','SENSITIVE'),
 ('ledger.read','ledger','View ledger and balances.','SENSITIVE'),
 ('ledger.adjust.request','ledger','Request compensating ledger adjustment.','CRITICAL'),
 ('ledger.adjust.approve','ledger','Approve compensating ledger adjustment.','CRITICAL'),
 ('settlements.read','settlements','View settlements and availability.','SENSITIVE'),
 ('payouts.read','payouts','View payout requests/history.','SENSITIVE'),
 ('payouts.request','payouts','Create manual payout request.','CRITICAL'),
 ('payouts.confirm','payouts','Approve/confirm manual payout.','CRITICAL'),
 ('risk.read','risk','View risk/compliance state.','SENSITIVE'),
 ('risk.manage','risk','Modify risk controls or account restrictions.','CRITICAL'),
 ('users.read','users','View control plane users/roles.','SENSITIVE'),
 ('users.manage','users','Manage control plane users and roles.','CRITICAL'),
 ('audit.read','audit','View immutable audit and approvals.','SENSITIVE'),
 ('system.read','system','View system settings and health.','NORMAL'),
 ('system.manage','system','Modify non-secret system configuration/feature flags.','CRITICAL')
ON CONFLICT (code) DO NOTHING;

INSERT INTO controlplane.role_permissions(role_id, permission_id)
SELECT r.id, p.id
FROM controlplane.roles r
CROSS JOIN controlplane.permissions p
WHERE r.code='SUPER_ADMIN'
ON CONFLICT DO NOTHING;

INSERT INTO controlplane.role_permissions(role_id, permission_id)
SELECT r.id, p.id
FROM controlplane.roles r
JOIN controlplane.permissions p ON p.code = ANY(
  CASE r.code
    WHEN 'VIEWER' THEN ARRAY['dashboard.read','merchants.read','providers.read','routing.read','transactions.read','system.read']::text[]
    WHEN 'AUDITOR' THEN ARRAY['dashboard.read','merchants.read','providers.read','routing.read','transactions.read','ledger.read','settlements.read','payouts.read','risk.read','users.read','audit.read','system.read']::text[]
    ELSE ARRAY[]::text[]
  END
)
WHERE r.code IN ('VIEWER','AUDITOR')
ON CONFLICT DO NOTHING;

INSERT INTO controlplane.role_permissions(role_id, permission_id)
SELECT r.id, p.id
FROM controlplane.roles r
JOIN controlplane.permissions p ON
  (r.code='OPERATIONS_ADMIN' AND p.code = ANY(ARRAY[
    'dashboard.read','onboarding.read','onboarding.approve','merchants.read','merchants.manage',
    'providers.read','providers.manage','routing.read','routing.manage','transactions.read',
    'transactions.reconcile','settlements.read','system.read'
  ]::text[]))
  OR
  (r.code='FINANCE_ADMIN' AND p.code = ANY(ARRAY[
    'dashboard.read','merchants.read','transactions.read','transactions.reconcile','ledger.read',
    'ledger.adjust.request','ledger.adjust.approve','settlements.read','payouts.read',
    'payouts.request','payouts.confirm','audit.read','system.read'
  ]::text[]))
  OR
  (r.code='RISK_ADMIN' AND p.code = ANY(ARRAY[
    'dashboard.read','onboarding.read','onboarding.approve','merchants.read','providers.read',
    'routing.read','transactions.read','ledger.read','settlements.read','risk.read','risk.manage',
    'audit.read','system.read'
  ]::text[]))
  OR
  (r.code='SUPPORT_ADMIN' AND p.code = ANY(ARRAY[
    'dashboard.read','onboarding.read','merchants.read','providers.read','routing.read',
    'transactions.read','settlements.read','system.read'
  ]::text[]))
WHERE r.code IN ('OPERATIONS_ADMIN','FINANCE_ADMIN','RISK_ADMIN','SUPPORT_ADMIN')
ON CONFLICT DO NOTHING;

INSERT INTO controlplane.system_settings(key,value,description)
VALUES
 ('core.display_name','"Atlas Financial Core"'::jsonb,'Logical name of the shared financial core.'),
 ('core.primary_product','"PIXBRASIL"'::jsonb,'Current primary product using the core.'),
 ('routing.default_activation_mode','"SHADOW"'::jsonb,'New routing policies default to SHADOW.'),
 ('security.critical_action_aal','"aal2"'::jsonb,'Minimum AAL for critical admin actions.'),
 ('security.maker_checker_default','true'::jsonb,'Critical financial actions default to maker/checker.')
ON CONFLICT (key) DO NOTHING;

INSERT INTO controlplane.feature_flags(key,enabled,config,description)
VALUES
 ('provider_auto_webhook_registration',false,'{}','Allow adapters to register provider webhooks automatically after explicit admin action.'),
 ('routing_enforcement',false,'{}','Global kill switch for ENFORCED routing.'),
 ('manual_payouts',false,'{}','Enable manual payout workflow after runtime validation.'),
 ('manual_ledger_adjustments',false,'{}','Enable compensating adjustment workflow after runtime validation.')
ON CONFLICT (key) DO NOTHING;

COMMENT ON SCHEMA controlplane IS
  'Private operational control plane for Atlas Financial Core products. Backend-only; no browser direct table access.';
COMMENT ON TABLE controlplane.provider_credential_versions IS
  'Stores only Vault references/fingerprints, never plaintext provider credentials.';
COMMENT ON TABLE controlplane.manual_adjustment_requests IS
  'Requests compensating ledger entries; existing ledger entries must never be edited in place.';
COMMENT ON TABLE controlplane.system_settings IS
  'Non-secret settings only. Provider/API secrets must be stored in Supabase Vault.';


-- ============================================================
-- SOURCE: db\core\002_controlplane_fk_indexes_v1.sql
-- ============================================================
-- Applied after controlplane_admin_core_v1.
-- Cover operational foreign keys before the Admin Control Plane starts querying them.

CREATE INDEX IF NOT EXISTS admin_user_roles_granted_by_idx
  ON controlplane.admin_user_roles(granted_by) WHERE granted_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS feature_flags_updated_by_idx
  ON controlplane.feature_flags(updated_by) WHERE updated_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS manual_adjustments_adjustment_ledger_tx_idx
  ON controlplane.manual_adjustment_requests(adjustment_ledger_transaction_id)
  WHERE adjustment_ledger_transaction_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS manual_adjustments_asset_idx
  ON controlplane.manual_adjustment_requests(asset_id);
CREATE INDEX IF NOT EXISTS manual_adjustments_original_ledger_tx_idx
  ON controlplane.manual_adjustment_requests(original_ledger_transaction_id)
  WHERE original_ledger_transaction_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS manual_adjustments_requested_by_idx
  ON controlplane.manual_adjustment_requests(requested_by, created_at DESC);
CREATE INDEX IF NOT EXISTS manual_adjustments_wallet_idx
  ON controlplane.manual_adjustment_requests(wallet_id) WHERE wallet_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS payout_requests_asset_idx
  ON controlplane.payout_requests(asset_id);
CREATE INDEX IF NOT EXISTS payout_requests_requested_by_idx
  ON controlplane.payout_requests(requested_by, created_at DESC);
CREATE INDEX IF NOT EXISTS payout_requests_wallet_idx
  ON controlplane.payout_requests(wallet_id) WHERE wallet_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS provider_credential_versions_created_by_idx
  ON controlplane.provider_credential_versions(created_by) WHERE created_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS provider_credential_versions_rotated_from_idx
  ON controlplane.provider_credential_versions(rotated_from_id) WHERE rotated_from_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS system_settings_updated_by_idx
  ON controlplane.system_settings(updated_by) WHERE updated_by IS NOT NULL;


-- ============================================================
-- SOURCE: db\core\003_account_memberships_client_portal.sql
-- ============================================================
-- Client Portal account memberships.
-- Keeps all core tables backend-only while enabling multi-account and multi-user access.

create table if not exists public.account_memberships (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.accounts(id) on delete cascade,
  user_id uuid not null references public.users(id) on delete cascade,
  role varchar(24) not null
    check (role in ('OWNER','ADMIN','FINANCE','VIEWER')),
  status varchar(16) not null default 'ACTIVE'
    check (status in ('ACTIVE','INVITED','SUSPENDED','REVOKED')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(account_id,user_id)
);

create index if not exists account_memberships_user_status_idx
  on public.account_memberships(user_id,status,account_id);

create index if not exists account_memberships_account_status_idx
  on public.account_memberships(account_id,status,user_id);

alter table public.account_memberships enable row level security;
revoke all on public.account_memberships from anon, authenticated;

insert into public.account_memberships(account_id,user_id,role,status,metadata)
select a.id,a.user_id,'OWNER','ACTIVE','{"source":"ACCOUNT_OWNER_BACKFILL"}'::jsonb
from public.accounts a
on conflict (account_id,user_id) do update
set status='ACTIVE',
    role=case
      when public.account_memberships.role='OWNER' then 'OWNER'
      else public.account_memberships.role
    end,
    updated_at=now();

comment on table public.account_memberships is
  'Account-level access for Personal and Business client portal users. Business accounts support multiple members and roles.';


-- ============================================================
-- SOURCE: db\core\004_prod_financial_runtime.sql
-- ============================================================
-- Production financial runtime support.
-- Applied to Atlas Financial Core before release.

alter table controlplane.payout_requests
  add column if not exists idempotency_key varchar(200);

create unique index if not exists payout_requests_account_id_idempotency_key_uq
  on controlplane.payout_requests(account_id,idempotency_key)
  where idempotency_key is not null;

create index if not exists payout_requests_status_created_idx
  on controlplane.payout_requests(status,created_at desc);

with brl as (
  select id from public.assets where code='BRL' and status='ACTIVE' limit 1
),
business_accounts as (
  select a.id as account_id,brl.id as asset_id
  from public.accounts a cross join brl
  where a.type='BUSINESS' and a.status <> 'CLOSED'
)
insert into public.wallets(id,account_id,asset_id,status,created_at,updated_at)
select gen_random_uuid(),ba.account_id,ba.asset_id,'ACTIVE',now(),now()
from business_accounts ba
on conflict (account_id,asset_id) do update
set updated_at=now();

with brl as (
  select id from public.assets where code='BRL' and status='ACTIVE' limit 1
)
insert into public.wallet_balances(
  id,wallet_id,available,pending,reserved,blocked,updated_at
)
select gen_random_uuid(),w.id,0,0,0,0,now()
from public.wallets w
join public.accounts a on a.id=w.account_id and a.type='BUSINESS'
join brl on brl.id=w.asset_id
on conflict (wallet_id) do nothing;

insert into public.ledger_accounts(
  id,code,type,owner_account_id,provider_id,asset_id,name,active,created_at,updated_at
)
select
  gen_random_uuid(),
  'CUSTOMER:' || a.id::text || ':BRL',
  'CUSTOMER',
  a.id,
  null,
  ass.id,
  'Customer BRL',
  true,
  now(),
  now()
from public.accounts a
join public.assets ass on ass.code='BRL'
where a.type='BUSINESS'
on conflict (code) do update
set active=true,updated_at=now();


-- ============================================================
-- SOURCE: db\core\005_function_search_path_hardening.sql
-- ============================================================
-- Guarded search_path hardening for optional backend-only financial functions.
DO $$
DECLARE
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'pixbrasil.ensure_brl_financial_accounts(uuid)',
    'pixbrasil.post_verified_pix_settlement(uuid)',
    'pixbrasil.release_due_settlements(integer)',
    'controlplane.create_manual_payout_ticket(uuid,uuid,numeric,text,text)',
    'controlplane.cancel_manual_payout_ticket(uuid,uuid)',
    'controlplane.reject_manual_payout(uuid,uuid,text)',
    'controlplane.mark_manual_payout_paid(uuid,uuid,text)',
    'controlplane.confirm_manual_payout(uuid,uuid)'
  ] LOOP
    IF to_regprocedure(fn) IS NOT NULL THEN
      EXECUTE format('ALTER FUNCTION %s SET search_path = pg_catalog, public, pixbrasil, controlplane', fn);
    END IF;
  END LOOP;
END $$;

-- ============================================================
-- SOURCE: db\pixbrasil\003_route_economics_release.sql
-- ============================================================
-- Route economics and release-policy separation.
-- Internal provider costs remain distinct from merchant-facing platform pricing.

create table if not exists pixbrasil.route_cost_profiles (
  id uuid primary key default gen_random_uuid(),
  code varchar(100) not null unique,
  name text not null,
  gateway_connection_id uuid not null references pixbrasil.gateway_connections(id) on delete restrict,
  release_class varchar(32) not null check (release_class in ('D0','D1','CUSTOM')),
  currency char(3) not null default 'BRL',
  status varchar(20) not null default 'DRAFT'
    check (status in ('DRAFT','ACTIVE','PAUSED','ARCHIVED')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists pixbrasil.route_cost_rules (
  id uuid primary key default gen_random_uuid(),
  route_cost_profile_id uuid not null references pixbrasil.route_cost_profiles(id) on delete cascade,
  direction varchar(16) not null check (direction in ('INBOUND','OUTBOUND')),
  rail varchar(24) not null check (rail in ('PIX','CRYPTO')),
  asset_code varchar(32),
  network_code varchar(32),
  fee_bps numeric(12,4) not null default 0 check (fee_bps >= 0),
  fixed_fee_brl numeric(18,2) not null default 0 check (fixed_fee_brl >= 0),
  min_amount_brl numeric(18,2),
  max_amount_brl numeric(18,2),
  enabled boolean not null default true,
  effective_from timestamptz not null default now(),
  effective_to timestamptz,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (min_amount_brl is null or min_amount_brl >= 0),
  check (max_amount_brl is null or max_amount_brl >= 0),
  check (min_amount_brl is null or max_amount_brl is null or min_amount_brl <= max_amount_brl),
  check (effective_to is null or effective_to > effective_from)
);

create index if not exists route_cost_rules_lookup_idx
  on pixbrasil.route_cost_rules(route_cost_profile_id, direction, rail, enabled, effective_from);

create table if not exists pixbrasil.release_profiles (
  id uuid primary key default gen_random_uuid(),
  code varchar(100) not null unique,
  name text not null,
  release_class varchar(32) not null check (release_class in ('D0','D1','CUSTOM')),
  status varchar(20) not null default 'DRAFT'
    check (status in ('DRAFT','ACTIVE','PAUSED','ARCHIVED')),
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists pixbrasil.release_rules (
  id uuid primary key default gen_random_uuid(),
  release_profile_id uuid not null references pixbrasil.release_profiles(id) on delete cascade,
  rail varchar(24) not null check (rail in ('PIX','CRYPTO')),
  asset_code varchar(32),
  network_code varchar(32),
  availability_mode varchar(32) not null
    check (availability_mode in ('IMMEDIATE','PROVIDER_RELEASE','FIXED_DELAY')),
  available_after_minutes integer,
  max_release_minutes integer,
  payout_mode varchar(32) not null
    check (payout_mode in ('AUTOMATIC','CONTROLLED','MANUAL_TICKET')),
  ticket_required boolean not null default false,
  enabled boolean not null default true,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (available_after_minutes is null or available_after_minutes >= 0),
  check (max_release_minutes is null or max_release_minutes > 0)
);

create index if not exists release_rules_lookup_idx
  on pixbrasil.release_rules(release_profile_id, rail, enabled);

create table if not exists pixbrasil.store_financial_profiles (
  store_id uuid primary key references pixbrasil.stores(id) on delete cascade,
  route_cost_profile_id uuid not null references pixbrasil.route_cost_profiles(id) on delete restrict,
  release_profile_id uuid not null references pixbrasil.release_profiles(id) on delete restrict,
  fee_profile_id uuid references pixbrasil.fee_profiles(id) on delete restrict,
  allow_cross_release_class_failover boolean not null default false,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists store_financial_profiles_route_idx
  on pixbrasil.store_financial_profiles(route_cost_profile_id);
create index if not exists store_financial_profiles_release_idx
  on pixbrasil.store_financial_profiles(release_profile_id);

alter table pixbrasil.route_cost_profiles enable row level security;
alter table pixbrasil.route_cost_rules enable row level security;
alter table pixbrasil.release_profiles enable row level security;
alter table pixbrasil.release_rules enable row level security;
alter table pixbrasil.store_financial_profiles enable row level security;

revoke all on pixbrasil.route_cost_profiles from anon, authenticated;
revoke all on pixbrasil.route_cost_rules from anon, authenticated;
revoke all on pixbrasil.release_profiles from anon, authenticated;
revoke all on pixbrasil.release_rules from anon, authenticated;
revoke all on pixbrasil.store_financial_profiles from anon, authenticated;

comment on table pixbrasil.route_cost_profiles is
  'Internal provider/route economics. Never use as merchant-facing commercial pricing.';
comment on table pixbrasil.release_profiles is
  'Funds availability and payout fulfillment policy, independent from provider routing.';
comment on table pixbrasil.store_financial_profiles is
  'Explicitly binds each store to route economics, release policy and optional commercial fee profile.';


-- ============================================================
-- SOURCE: db\pixbrasil\004_merchant_api_keys.sql
-- ============================================================
-- Server-to-server merchant API key foundation.
-- Plaintext API keys are never persisted.

create table if not exists pixbrasil.merchant_api_keys (
  id uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references pixbrasil.merchants(id) on delete cascade,
  name varchar(120) not null,
  key_prefix varchar(40) not null,
  key_hash char(64) not null unique,
  scopes text[] not null default '{}'::text[],
  status varchar(16) not null default 'ACTIVE'
    check (status in ('ACTIVE','REVOKED','EXPIRED')),
  expires_at timestamptz,
  last_used_at timestamptz,
  created_by uuid references auth.users(id) on delete set null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  revoked_at timestamptz
);

create index if not exists merchant_api_keys_lookup_idx
  on pixbrasil.merchant_api_keys(key_prefix, status);
create index if not exists merchant_api_keys_merchant_idx
  on pixbrasil.merchant_api_keys(merchant_id, status, created_at desc);

create table if not exists pixbrasil.merchant_api_key_store_grants (
  api_key_id uuid not null references pixbrasil.merchant_api_keys(id) on delete cascade,
  store_id uuid not null references pixbrasil.stores(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(api_key_id, store_id)
);

alter table pixbrasil.merchant_api_keys enable row level security;
alter table pixbrasil.merchant_api_key_store_grants enable row level security;

revoke all on pixbrasil.merchant_api_keys from anon, authenticated;
revoke all on pixbrasil.merchant_api_key_store_grants from anon, authenticated;

insert into controlplane.feature_flags(key,enabled,config,description)
values(
  'pilot_live_execution',
  false,
  '{"merchantCodes":["NOVIDADES_STORE"]}'::jsonb,
  'Allows explicitly scoped PiXBrasil live-pilot payment execution while global routing_enforcement remains disabled.'
)
on conflict (key) do nothing;

comment on table pixbrasil.merchant_api_keys is
  'Server-to-server merchant API keys. Only SHA-256 hashes are persisted; plaintext is returned once at creation.';


-- ============================================================
-- SOURCE: db\pixbrasil\006_route_economics_indexes.sql
-- ============================================================
-- Cover new foreign keys identified by Supabase performance advisor.

create index if not exists merchant_api_key_store_grants_store_idx
  on pixbrasil.merchant_api_key_store_grants(store_id);

create index if not exists merchant_api_keys_created_by_idx
  on pixbrasil.merchant_api_keys(created_by)
  where created_by is not null;

create index if not exists route_cost_profiles_gateway_connection_idx
  on pixbrasil.route_cost_profiles(gateway_connection_id);

create index if not exists store_financial_profiles_fee_idx
  on pixbrasil.store_financial_profiles(fee_profile_id)
  where fee_profile_id is not null;


-- ============================================================
-- SOURCE: db\pixbrasil\007_merchant_webhooks.sql
-- ============================================================
-- Merchant outbound webhooks for PiXBrasil API integrations.

create table if not exists pixbrasil.merchant_webhook_endpoints (
  id uuid primary key default gen_random_uuid(),
  merchant_id uuid not null references pixbrasil.merchants(id) on delete cascade,
  name varchar(120) not null,
  endpoint_url text not null,
  vault_secret_id uuid not null,
  secret_fingerprint char(64) not null,
  events text[] not null default array[
    'payment.pending','payment.succeeded','payment.failed','payment.canceled'
  ]::text[],
  status varchar(16) not null default 'ACTIVE'
    check (status in ('ACTIVE','PAUSED','REVOKED')),
  failure_count integer not null default 0 check (failure_count >= 0),
  last_delivery_at timestamptz,
  last_error text,
  created_by_api_key_id uuid references pixbrasil.merchant_api_keys(id) on delete set null,
  metadata jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  revoked_at timestamptz,
  unique(merchant_id,endpoint_url)
);

create index if not exists merchant_webhook_endpoints_active_idx
  on pixbrasil.merchant_webhook_endpoints(merchant_id,status)
  where status='ACTIVE';

create table if not exists pixbrasil.merchant_webhook_deliveries (
  id uuid primary key default gen_random_uuid(),
  endpoint_id uuid not null references pixbrasil.merchant_webhook_endpoints(id) on delete cascade,
  merchant_id uuid not null references pixbrasil.merchants(id) on delete cascade,
  payment_intent_id uuid references pixbrasil.payment_intents(id) on delete set null,
  event_type varchar(80) not null,
  payload jsonb not null,
  status varchar(24) not null default 'PENDING'
    check (status in ('PENDING','DELIVERED','FAILED')),
  attempt_count integer not null default 0 check (attempt_count >= 0),
  http_status integer,
  response_excerpt text,
  last_attempt_at timestamptz,
  next_attempt_at timestamptz,
  error text,
  created_at timestamptz not null default now(),
  delivered_at timestamptz
);

create index if not exists merchant_webhook_deliveries_endpoint_idx
  on pixbrasil.merchant_webhook_deliveries(endpoint_id,created_at desc);

create index if not exists merchant_webhook_deliveries_retry_idx
  on pixbrasil.merchant_webhook_deliveries(status,next_attempt_at)
  where status='FAILED';

alter table pixbrasil.merchant_webhook_endpoints enable row level security;
alter table pixbrasil.merchant_webhook_deliveries enable row level security;

revoke all on pixbrasil.merchant_webhook_endpoints from anon, authenticated;
revoke all on pixbrasil.merchant_webhook_deliveries from anon, authenticated;

comment on table pixbrasil.merchant_webhook_endpoints is
  'Merchant-owned HTTPS webhook endpoints. Signing secrets live only in Supabase Vault.';
comment on table pixbrasil.merchant_webhook_deliveries is
  'Auditable outbound merchant webhook attempts. Failed deliveries are retained for replay tooling.';


-- ============================================================
-- SOURCE: db\pixbrasil\008_merchant_webhook_indexes.sql
-- ============================================================
-- Cover merchant webhook foreign keys identified by Supabase performance advisor.

create index if not exists merchant_webhook_deliveries_merchant_idx
  on pixbrasil.merchant_webhook_deliveries(merchant_id, created_at desc);

create index if not exists merchant_webhook_deliveries_payment_idx
  on pixbrasil.merchant_webhook_deliveries(payment_intent_id)
  where payment_intent_id is not null;

create index if not exists merchant_webhook_endpoints_creator_idx
  on pixbrasil.merchant_webhook_endpoints(created_by_api_key_id)
  where created_by_api_key_id is not null;


-- ============================================================
-- SOURCE: db\pixbrasil\010_merchant_webhook_delivery_dedupe.sql
-- ============================================================
-- Production webhook delivery idempotency.
-- Prevent duplicate merchant payment-event deliveries per endpoint/payment/event.

create unique index if not exists merchant_webhook_deliveries_payment_event_uq
  on pixbrasil.merchant_webhook_deliveries(
    endpoint_id,
    payment_intent_id,
    event_type
  )
  where payment_intent_id is not null;


