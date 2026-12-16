#!/usr/bin/env node
/**
 * PiXBrasil first admin bootstrap. Private operator shell, never browser/CI logs.
 * Install locked services/api dependencies first. Load DATABASE_URL (TLS
 * verify-full with trusted CA), SUPABASE_URL and, for invite only, the private
 * SUPABASE_SERVICE_ROLE_KEY. Verify recipient mailbox and Auth redirect allowlist.
 *   node scripts/bootstrap-admin.mjs invite
 * After recipient accepts invite, sets password and verifies TOTP:
 *   ADMIN_AUTH_USER_ID=<UUID from invitation / dashboard> node scripts/bootstrap-admin.mjs grant
 * No existing account is promoted implicitly. Never print credentials.
 */
import { createRequire } from "node:module";
const require = createRequire(new URL("../services/api/package.json", import.meta.url));
const { Client } = require("pg");

const PROJECT = "caycwnnuhsvhpcykllhx";
const EXPECTED_URL = "https://" + PROJECT + ".supabase.co";
const EMAIL = "admin@pixbrasil.org";
const { SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, DATABASE_URL, ADMIN_AUTH_USER_ID } = process.env;
const mode = process.argv[2];
function assert(ok, message) { if (!ok) throw new Error(message); }
let client;
try {
  assert(mode === "invite" || mode === "grant", "Choose invite or grant.");
  assert((SUPABASE_URL || "").replace(/\/$/, "") === EXPECTED_URL, "Unexpected Supabase project.");
  assert(DATABASE_URL, "Missing private DATABASE_URL.");
  const dbUrl = new URL(DATABASE_URL);
  assert(dbUrl.hostname === "db." + PROJECT + ".supabase.co" ||
    (dbUrl.hostname.endsWith(".pooler.supabase.com") && decodeURIComponent(dbUrl.username).endsWith("." + PROJECT)), "Unexpected database target.");
  assert(dbUrl.searchParams.get("sslmode") === "verify-full", "Use TLS verify-full and trusted CA.");
  client = new Client({ connectionString: DATABASE_URL, connectionTimeoutMillis: 5000 });
  await client.connect();
  const role = await client.query("select id from controlplane.roles where code='SUPER_ADMIN' and active=true");
  assert(role.rowCount === 1, "Active SUPER_ADMIN role required.");
  const users = await client.query("select id, email_confirmed_at from auth.users where lower(email)=$1", [EMAIL]);
  if (mode === "invite") {
    assert(users.rowCount === 0, "Auth user already exists; inspect private dashboard before grant.");
    assert(SUPABASE_SERVICE_ROLE_KEY, "Missing private service role key.");
    const endpoint = new URL(EXPECTED_URL + "/auth/v1/invite");
    endpoint.searchParams.set("redirect_to", "https://admin.pixbrasil.org/reset-password");
    const response = await fetch(endpoint, {
      method:"POST",
      headers:{apikey:SUPABASE_SERVICE_ROLE_KEY,authorization:"Bearer "+SUPABASE_SERVICE_ROLE_KEY,"content-type":"application/json"},
      body:JSON.stringify({email:EMAIL}),
      signal:AbortSignal.timeout(15000),
    });
    assert(response.ok, "Invite request failed (HTTP "+response.status+"). Check Auth settings.");
    console.log("Invite accepted by Auth. No admin grant yet. Recipient must set password and enroll TOTP.");
  } else {
    assert(ADMIN_AUTH_USER_ID && /^[0-9a-f-]{36}$/i.test(ADMIN_AUTH_USER_ID), "Explicit verified Auth user UUID required.");
    await client.query("BEGIN");
    const user = await client.query("select id from auth.users where id=$1::uuid and lower(email)=$2 and email_confirmed_at is not null for update", [ADMIN_AUTH_USER_ID,EMAIL]);
    assert(user.rowCount === 1, "Confirmed, exact invited user required.");
    const factor = await client.query("select 1 from auth.mfa_factors where user_id=$1::uuid and factor_type='totp' and status='verified' limit 1", [ADMIN_AUTH_USER_ID]);
    assert(factor.rowCount === 1, "Verified TOTP factor required before grant.");
    const admin = await client.query("insert into controlplane.admin_users(auth_user_id,display_name,status,require_mfa,metadata) values($1::uuid,'PiXBrasil Master Admin','ACTIVE',true,'{\"bootstrap\":\"exec002\"}'::jsonb) on conflict(auth_user_id) do nothing returning id", [ADMIN_AUTH_USER_ID]);
    let id = admin.rows[0]?.id;
    if (!id) {
      const existing = await client.query("select id from controlplane.admin_users where auth_user_id=$1::uuid and status='ACTIVE' and require_mfa=true", [ADMIN_AUTH_USER_ID]);
      assert(existing.rowCount === 1, "Existing suspended/disabled or non-MFA admin requires separate review.");
      id=existing.rows[0].id;
    }
    await client.query("insert into controlplane.admin_user_roles(admin_user_id,role_id,metadata) values($1::uuid,$2::uuid,'{\"bootstrap\":\"exec002\"}'::jsonb) on conflict(admin_user_id,role_id) do nothing", [id,role.rows[0].id]);
    const granted = await client.query("select 1 from controlplane.admin_user_roles where admin_user_id=$1::uuid and role_id=$2::uuid and (expires_at is null or expires_at>now())", [id,role.rows[0].id]);
    assert(granted.rowCount === 1, "Role grant missing or expired; separate review required.");
    await client.query("COMMIT");
    console.log("Verified admin and SUPER_ADMIN role created/confirmed. AAL2 login still requires live acceptance.");
  }
} catch (error) {
  if (client) await client.query("ROLLBACK").catch(()=>{});
  // Avoid logging connection strings, token values, HTTP bodies or database errors containing data.
  console.error("Bootstrap stopped. Verify mode, target, TLS, Auth confirmation, MFA and role setup privately.");
  process.exitCode=1;
} finally {
  if (client) await client.end().catch(()=>{});
}
