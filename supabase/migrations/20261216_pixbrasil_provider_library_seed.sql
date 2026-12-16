-- PiXBrasil Provider Library Initialization (EXEC-002)
-- Registers PIXGO (priority) and MISTICPAY (complementary) in DISABLED state.
-- Zero credentials, zero active financial routes, zero fake balances.
-- Activation requires Vault credentials + connection test + Shadow promotion.

INSERT INTO public.providers (code, name, type, environment, status, metadata)
VALUES
  (
    'PIXGO',
    'PixGo (Priority PIX / DePix Rail)',
    'HYBRID'::public."ProviderType",
    'PRODUCTION'::public."ProviderEnvironment",
    'DISABLED'::public."ProviderStatus",
    '{"priority": 1, "rails": ["PIX", "DEPIX"], "requiresVaultCredentials": true, "shadowRequired": true}'::jsonb
  ),
  (
    'MISTICPAY',
    'MisticPay (Complementary PIX Rail)',
    'FIAT'::public."ProviderType",
    'PRODUCTION'::public."ProviderEnvironment",
    'DISABLED'::public."ProviderStatus",
    '{"priority": 2, "rails": ["PIX"], "requiresVaultCredentials": true, "shadowRequired": true}'::jsonb
  )
ON CONFLICT (code) DO NOTHING;
