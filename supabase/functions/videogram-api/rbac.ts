import {
  getDoc,
  newAutoId,
  serverTimestamp,
  setDoc,
  verifySupabaseJwt,
} from "./supabaseRest.ts";

export type StaffRoleKey =
  | "super_admin"
  | "admin"
  | "moderator"
  | "tournament_manager"
  | "finance_admin"
  | "support"
  | "user";

export const ROLE_PERMISSION_MATRIX: Record<StaffRoleKey, readonly string[]> = {
  super_admin: [
    "dashboard.view",
    "users.search",
    "users.inspect",
    "users.warn",
    "users.restrict",
    "users.suspend",
    "users.reinstate",
    "users.verify",
    "users.notes",
    "moderation.view",
    "moderation.assign",
    "moderation.act",
    "moderation.resolve_appeal",
    "tournaments.view",
    "tournaments.manage",
    "tournaments.announce",
    "wallet.view_all",
    "finance.view",
    "finance.reconcile",
    "finance.refund",
    "finance.export",
    "roles.view",
    "roles.manage",
    "audit.view",
    "config.manage",
    "rewards.view",
    "rewards.manage",
  ],
  admin: [
    "dashboard.view",
    "users.search",
    "users.inspect",
    "users.warn",
    "users.restrict",
    "users.suspend",
    "users.reinstate",
    "users.verify",
    "users.notes",
    "moderation.view",
    "moderation.assign",
    "moderation.act",
    "moderation.resolve_appeal",
    "tournaments.view",
    "tournaments.manage",
    "tournaments.announce",
    "finance.view",
    "roles.view",
    "audit.view",
    "rewards.view",
    "rewards.manage",
  ],
  moderator: [
    "dashboard.view",
    "users.search",
    "users.inspect",
    "users.warn",
    "users.restrict",
    "users.suspend",
    "users.reinstate",
    "users.notes",
    "moderation.view",
    "moderation.assign",
    "moderation.act",
    "moderation.resolve_appeal",
    "tournaments.view",
    "audit.view",
    "rewards.view",
  ],
  tournament_manager: [
    "dashboard.view",
    "tournaments.view",
    "tournaments.manage",
    "tournaments.announce",
    "rewards.view",
  ],
  finance_admin: [
    "dashboard.view",
    "users.search",
    "users.inspect",
    "wallet.view_all",
    "finance.view",
    "finance.reconcile",
    "finance.refund",
    "finance.export",
    "audit.view",
    "rewards.view",
    "rewards.manage",
  ],
  support: [
    "dashboard.view",
    "users.search",
    "users.inspect",
    "users.notes",
    "moderation.view",
    "tournaments.view",
  ],
  user: [],
};

export function normalizeRoleKey(raw: unknown): StaffRoleKey {
  if (typeof raw !== "string") return "user";
  switch (raw.trim().toLowerCase()) {
    case "super_admin":
      return "super_admin";
    case "admin":
      return "admin";
    case "moderator":
      return "moderator";
    case "tournament_manager":
    case "organizer":
      return "tournament_manager";
    case "finance_admin":
    case "financial_manager":
      return "finance_admin";
    case "support":
    case "support_agent":
      return "support";
    default:
      return "user";
  }
}

export function roleHasPermission(role: StaffRoleKey, permission: string): boolean {
  return ROLE_PERMISSION_MATRIX[role]?.includes(permission) ?? false;
}

export interface AuthenticatedStaffContext {
  uid: string;
  email: string | null;
  role: StaffRoleKey;
  displayName: string;
  accountStatus: string;
}

export const CORS_HEADERS: Record<string, string> = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-webhook-secret",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};

export function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...CORS_HEADERS,
      "Content-Type": "application/json",
    },
  });
}

export async function readJsonBody<T extends Record<string, unknown>>(
  req: Request
): Promise<T> {
  try {
    const parsed = await req.json();
    return (parsed && typeof parsed === "object" ? parsed : {}) as T;
  } catch {
    return {} as T;
  }
}

export async function verifyAuthenticatedContext(
  req: Request
): Promise<{ ctx?: AuthenticatedStaffContext; error?: Response }> {
  if (req.method !== "POST") {
    return { error: jsonResponse({ error: "Method Not Allowed" }, 405) };
  }

  const authHeader = req.headers.get("authorization") || "";
  const idToken = authHeader.startsWith("Bearer ")
    ? authHeader.slice(7).trim()
    : "";
  if (!idToken) {
    return {
      error: jsonResponse({ error: "Missing Authorization Bearer token" }, 401),
    };
  }

  try {
    const decoded = await verifySupabaseJwt(idToken);
    const uid = decoded.uid;

    const [userDoc, roleDoc] = await Promise.all([
      getDoc(`users/${uid}`),
      getDoc(`adminRoles/${uid}`),
    ]);

    const userData = userDoc.data;
    const accountStatus =
      typeof userData.accountStatus === "string"
        ? userData.accountStatus
        : "active";
    if (accountStatus === "suspended") {
      return {
        error: jsonResponse(
          { error: "Account is suspended and cannot perform operations." },
          403
        ),
      };
    }

    // The Postgres admin_roles row is the live source of truth.
    const trustedRole: StaffRoleKey =
      roleDoc.exists && roleDoc.data.active === true
        ? normalizeRoleKey(roleDoc.data.role)
        : "user";

    const displayName =
      (typeof userData.fullName === "string" && userData.fullName) ||
      (typeof userData.username === "string" && userData.username) ||
      decoded.name ||
      decoded.email ||
      uid;

    return {
      ctx: {
        uid,
        email: decoded.email,
        role: trustedRole,
        displayName,
        accountStatus,
      },
    };
  } catch (err) {
    // Log only safe verification metadata. Never log the bearer token or decoded claims.
    const error = err instanceof Error ? err : new Error("Unknown token verification error");
    const code = typeof (err as { code?: unknown })?.code === "string"
      ? (err as { code: string }).code
      : "UNKNOWN";
    console.error("[auth] Supabase JWT verification failed", {
      name: error.name,
      code,
      message: error.message.slice(0, 240),
    });
    const msg = error.message.includes("SUPABASE_")
      ? error.message
      : "Supabase authentication failed. Please sign in again.";
    return {
      error: jsonResponse(
        { error: msg, code: "SUPABASE_TOKEN_VERIFICATION_FAILED" },
        401
      ),
    };
  }
}

export async function requireStaffPermission(
  req: Request,
  permission: string
): Promise<{ ctx?: AuthenticatedStaffContext; error?: Response }> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified;

  if (!roleHasPermission(verified.ctx.role, permission)) {
    return {
      error: jsonResponse(
        {
          error: `Permission '${permission}' denied for role '${verified.ctx.role}'.`,
        },
        403
      ),
    };
  }
  return verified;
}

export async function writeAdminAuditLog(params: {
  actorUid: string;
  actorName: string;
  actorRole: StaffRoleKey;
  actionType: string;
  category:
    | "roles"
    | "user_management"
    | "moderation"
    | "tournament"
    | "finance"
    | "config"
    | "rewards";
  targetCollection: string;
  targetId: string;
  targetUid?: string | null;
  reason: string;
  beforeSummary?: Record<string, unknown> | null;
  afterSummary?: Record<string, unknown> | null;
}): Promise<string> {
  const logId = newAutoId();
  await setDoc(`adminAuditLogs/${logId}`, {
    logId,
    actorUid: params.actorUid,
    actorName: params.actorName.slice(0, 80),
    actorRole: params.actorRole,
    actionType: params.actionType,
    category: params.category,
    targetCollection: params.targetCollection,
    targetId: params.targetId,
    targetUid: params.targetUid ?? null,
    reason: params.reason.trim().slice(0, 500),
    beforeSummary: params.beforeSummary ?? null,
    afterSummary: params.afterSummary ?? null,
    createdAt: serverTimestamp(),
  });
  return logId;
}
