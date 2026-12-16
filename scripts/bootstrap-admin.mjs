#!/usr/bin/env node
/**
 * PiXBrasil Authorized Master Admin Bootstrap (Invite-Only, Zero Passwords)
 *
 * Usage (on private operator shell / VPS with env vars loaded):
 *   SUPABASE_URL=https://caycwnnuhsvhpcykllhx.supabase.co \
 *   SUPABASE_SERVICE_ROLE_KEY=... \
 *   DATABASE_URL=postgresql://... \
 *   ADMIN_EMAIL=admin@pixbrasil.org \
 *   node scripts/bootstrap-admin.mjs
 *
 * Never stores or logs passwords. Sends a secure Supabase invite email,
 * creates/links public.users and grants SUPER_ADMIN in controlplane.admin_users.
 */

import pg from "pg";

const { SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, DATABASE_URL } = process.env;
const ADMIN_EMAIL = (process.env.ADMIN_EMAIL || "admin@pixbrasil.org").trim().toLowerCase();

if (!SUPABASE_URL || !SUPABASE_SERVICE_ROLE_KEY || !DATABASE_URL) {
  console.error("Missing required env: SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, DATABASE_URL");
  process.exit(1);
}

const inviteRes = await fetch(`${SUPABASE_URL.replace(/\/$/, "")}/auth/v1/invite`, {
  method: "POST",
  headers: {
    apikey: SUPABASE_SERVICE_ROLE_KEY,
    authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
    "content-type": "application/json",
  },
  body: JSON.stringify({
    email: ADMIN_EMAIL,
    data: { role: "SUPER_ADMIN", mfa_required: true },
  }),
});

const inviteJson = await inviteRes.json().catch(() => ({}));
let authUserId = inviteJson?.id || inviteJson?.user?.id || null;

if (!inviteRes.ok && !authUserId) {
  // If user already exists in auth.users, look up by email safely
  const listRes = await fetch(
    `${SUPABASE_URL.replace(/\/$/, "")}/auth/v1/admin/users?page=1&per_page=100`,
    {
      headers: {
        apikey: SUPABASE_SERVICE_ROLE_KEY,
        authorization: `Bearer ${SUPABASE_SERVICE_ROLE_KEY}`,
      },
    },
  );
  const listJson = await listRes.json().catch(() => ({}));
  const found = (listJson?.users || []).find((u) => String(u.email || "").toLowerCase() === ADMIN_EMAIL);
  authUserId = found?.id || null;
}

if (!authUserId) {
  console.error("Failed to invite or locate Supabase auth user for", ADMIN_EMAIL, "status=", inviteRes.status);
  process.exit(1);
}

const client = new pg.Client({ connectionString: DATABASE_URL, ssl: { rejectUnauthorized: false } });
await client.connect();
try {
  await client.query("BEGIN");
  const userRes = await client.query(
    `INSERT INTO public.users (auth_user_id, email, status, metadata)
     VALUES ($1::uuid, $2, 'ACTIVE', '{"mfa_required": true, "bootstrap": "exec002"}'::jsonb)
     ON CONFLICT (auth_user_id) DO UPDATE SET email = EXCLUDED.email, status = 'ACTIVE', updated_at = now()
     RETURNING id`,
    [authUserId, ADMIN_EMAIL],
  );
  const userId = userRes.rows[0].id;

  const roleRes = await client.query(
    `SELECT id FROM controlplane.roles WHERE code IN ('SUPER_ADMIN', 'ADMIN') ORDER BY CASE WHEN code = 'SUPER_ADMIN' THEN 0 ELSE 1 END LIMIT 1`,
  );
  const roleId = roleRes.rows[0]?.id ?? null;

  await client.query(
    `INSERT INTO controlplane.admin_users (auth_user_id, email, status, mfa_required, metadata)
     VALUES ($1::uuid, $2, 'ACTIVE', true, jsonb_build_object('user_id', $3::text, 'role_id', $4::text, 'bootstrap', 'exec002'))
     ON CONFLICT (auth_user_id) DO UPDATE SET status = 'ACTIVE', mfa_required = true, updated_at = now()`,
    [authUserId, ADMIN_EMAIL, userId, roleId],
  );

  await client.query("COMMIT");
  console.log(JSON.stringify({ ok: true, email: ADMIN_EMAIL, authUserId, userId, mfaRequired: true }));
} catch (err) {
  await client.query("ROLLBACK");
  console.error("Bootstrap failed:", err instanceof Error ? err.message : String(err));
  process.exit(1);
} finally {
  await client.end();
}
