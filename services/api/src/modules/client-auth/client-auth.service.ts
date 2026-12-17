import {
  ForbiddenException,
  Injectable,
  ServiceUnavailableException,
  UnauthorizedException,
} from "@nestjs/common";
import { DatabaseService } from "../database/database.service";
import type { ClientAccountAccess, ClientContext } from "./client-auth.types";
import {
  decodeValidatedJwtClaims,
  extractBearerToken,
} from "../auth/admin-auth.utils";

interface SupabaseAuthUser {
  id?: string;
  email?: string;
  user_metadata?: {
    full_name?: string;
    account_type?: string;
    trade_name?: string;
    legal_name?: string;
  };
}

interface ClientUserRow {
  user_id: string;
  auth_user_id: string;
  user_status: string;
}

interface ClientAccountRow {
  account_id: string;
  account_type: ClientAccountAccess["accountType"];
  account_status: string;
  kyc_status: string;
  role: ClientAccountAccess["role"];
  base_currency: string;
}

@Injectable()
export class ClientAuthService {
  private readonly supabaseUrl = process.env.SUPABASE_URL
    ?.trim()
    .replace(/\/+$/, "");
  private readonly publishableKey =
    process.env.SUPABASE_PUBLISHABLE_KEY?.trim();

  constructor(private readonly database: DatabaseService) {}

  async authenticate(authorization?: string): Promise<ClientContext> {
    if (!this.supabaseUrl || !this.publishableKey) {
      throw new ServiceUnavailableException(
        "Supabase Auth runtime configuration is incomplete.",
      );
    }

    const token = extractBearerToken(authorization);
    const authUser = await this.validateWithSupabaseAuth(token);
    const claims = decodeValidatedJwtClaims(token);

    if (!authUser.id || claims.sub !== authUser.id) {
      throw new UnauthorizedException("Supabase token subject mismatch.");
    }

    const userResult = await this.database.query<ClientUserRow>(
      `
      select
        u.id as user_id,
        u.auth_user_id,
        u.status::text as user_status
      from public.users u
      where u.auth_user_id=$1::uuid
        and u.status in ('ACTIVE','PENDING')
      limit 1
      `,
      [authUser.id],
    );

    let user = userResult.rows[0];
    if (!user) {
      user = await this.bootstrapClientProfile(authUser);
    }

    const accountResult = await this.database.query<ClientAccountRow>(
      `
      select
        a.id as account_id,
        a.type::text as account_type,
        a.status::text as account_status,
        a.kyc_status::text as kyc_status,
        am.role,
        a.base_currency
      from public.account_memberships am
      join public.accounts a on a.id=am.account_id
      where am.user_id=$1::uuid
        and am.status='ACTIVE'
        and a.status <> 'CLOSED'
      order by
        case a.type::text
          when 'BUSINESS' then 0
          when 'INDIVIDUAL' then 1
          else 2
        end,
        a.created_at asc
      `,
      [user.user_id],
    );

    return {
      authUserId: user.auth_user_id,
      userId: user.user_id,
      email: authUser.email,
      userStatus: user.user_status,
      aal: claims.aal,
      accounts: accountResult.rows.map((row) => ({
        accountId: row.account_id,
        accountType: row.account_type,
        accountStatus: row.account_status,
        kycStatus: row.kyc_status,
        role: row.role,
        baseCurrency: row.base_currency,
      })),
    };
  }

  private async validateWithSupabaseAuth(
    token: string,
  ): Promise<SupabaseAuthUser> {
    let response: Response;
    try {
      response = await fetch(`${this.supabaseUrl}/auth/v1/user`, {
        headers: {
          apikey: this.publishableKey!,
          Authorization: `Bearer ${token}`,
        },
        signal: AbortSignal.timeout(5_000),
      });
    } catch {
      throw new ServiceUnavailableException(
        "Supabase Auth is temporarily unavailable.",
      );
    }

    if (!response.ok) {
      throw new UnauthorizedException("Invalid or expired Supabase session.");
    }

    return (await response.json()) as SupabaseAuthUser;
  }

  /**
   * Legitimate self-service onboarding bootstrap for newly registered Personal or Business
   * Supabase Auth users. Never fabricates KYC documents, approvals, or financial balances.
   */
  private async bootstrapClientProfile(
    authUser: SupabaseAuthUser,
  ): Promise<ClientUserRow> {
    const authUserId = authUser.id!;
    const email = (authUser.email ?? "").trim().toLowerCase();
    const fullName =
      (authUser.user_metadata?.full_name ?? "").trim() ||
      email.split("@")[0] ||
      "Client";
    const rawType = String(authUser.user_metadata?.account_type ?? "INDIVIDUAL")
      .trim()
      .toUpperCase();
    const accountType = rawType === "BUSINESS" ? "BUSINESS" : "INDIVIDUAL";

    return this.database.transaction(async (client) => {
      const existing = await client.query<ClientUserRow>(
        `select id as user_id, auth_user_id, status::text as user_status
         from public.users where auth_user_id=$1::uuid limit 1`,
        [authUserId],
      );
      let row = existing.rows[0];
      if (!row) {
        const insUser = await client.query<ClientUserRow>(
          `insert into public.users (auth_user_id, email, status, metadata)
           values ($1::uuid, $2, 'ACTIVE', $3::jsonb)
           returning id as user_id, auth_user_id, status::text as user_status`,
          [authUserId, email, JSON.stringify({ full_name: fullName })],
        );
        row = insUser.rows[0]!;
      }

      const accIns = await client.query<{ id: string }>(
        `insert into public.accounts (user_id, type, status, kyc_status, identity_level, country_code, base_currency)
         values ($1::uuid, $2::"AccountType", 'ACTIVE', 'PENDING', 'BASIC', 'BR', 'BRL')
         returning id`,
        [row.user_id, accountType],
      );
      const accountId = accIns.rows[0]!.id;

      await client.query(
        `insert into public.account_memberships (account_id, user_id, role, status)
         values ($1::uuid, $2::uuid, 'OWNER', 'ACTIVE')
         on conflict do nothing`,
        [accountId, row.user_id],
      );

      // Provision zero-balance BRL wallet
      const brlAsset = await client.query<{ id: string }>(
        `select id from public.assets where code='BRL' limit 1`,
      );
      if (brlAsset.rows[0]) {
        const wIns = await client.query<{ id: string }>(
          `insert into public.wallets (account_id, asset_id, status)
           values ($1::uuid, $2::uuid, 'ACTIVE')
           returning id`,
          [accountId, brlAsset.rows[0].id],
        );
        await client.query(
          `insert into public.wallet_balances (wallet_id, available, pending, reserved, blocked)
           values ($1::uuid, 0, 0, 0, 0)
           on conflict do nothing`,
          [wIns.rows[0]!.id],
        );
      }

      if (accountType === "BUSINESS") {
        const tradeName =
          (authUser.user_metadata?.trade_name ?? fullName).trim().slice(0, 120);
        const legalName =
          (authUser.user_metadata?.legal_name ?? tradeName).trim().slice(0, 120);
        const mIns = await client.query<{ id: string }>(
          `insert into pixbrasil.merchants (account_id, trade_name, legal_name, tier_code, status)
           values ($1::uuid, $2, $3, 'BUSINESS_START', 'ACTIVE')
           returning id`,
          [accountId, tradeName, legalName],
        );
        const storeCode = `store-${accountId.slice(0, 8)}`;
        await client.query(
          `insert into pixbrasil.stores (merchant_id, code, name, currency, status)
           values ($1::uuid, $2, $3, 'BRL', 'ACTIVE')`,
          [mIns.rows[0]!.id, storeCode, `${tradeName} Store`],
        );
      }

      return row;
    });
  }
}
