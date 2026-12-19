// Supabase Auth + PostgREST Service-Role Client for VideoGram Edge Functions
// Provides JWT authentication, atomic Postgres document/query operations, and notifications.

const SERVER_TIMESTAMP_TOKEN = { __vgServerTimestamp: true } as const;
export function serverTimestamp(): typeof SERVER_TIMESTAMP_TOKEN {
  return SERVER_TIMESTAMP_TOKEN;
}

export function timestampMillis(ms: number): Date {
  return new Date(ms);
}

export function getSupabaseUrl(): string {
  return (Deno.env.get("SUPABASE_URL") || "").trim().replace(/\/+$/, "");
}

export function getServiceRoleKey(): string {
  return (Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "").trim();
}

export function getAnonKey(): string {
  return (Deno.env.get("SUPABASE_ANON_KEY") || "").trim();
}

export function getSupabaseProjectRef(): string {
  const url = getSupabaseUrl();
  if (!url) return "unconfigured";
  const match = url.match(/^https?:\/\/([^./]+)\./i);
  return match?.[1] || "supabase";
}

export function isSupabaseConfigured(): boolean {
  return Boolean(getSupabaseUrl() && getServiceRoleKey());
}

export function getServiceRoleHeaders(
  extra: Record<string, string> = {}
): Record<string, string> {
  const serviceKey = getServiceRoleKey();
  if (!getSupabaseUrl() || !serviceKey) {
    throw new Error(
      "SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY must be configured in Supabase Edge Function Secrets."
    );
  }
  return {
    apikey: serviceKey,
    Authorization: `Bearer ${serviceKey}`,
    "Content-Type": "application/json",
    ...extra,
  };
}

export interface DecodedSupabaseUser {
  uid: string;
  email: string | null;
  name: string | null;
  roleClaim: unknown;
}

export async function verifySupabaseJwt(
  accessToken: string
): Promise<DecodedSupabaseUser> {
  const baseUrl = getSupabaseUrl();
  const apiKey = getServiceRoleKey() || getAnonKey();
  if (!baseUrl || !apiKey) {
    throw new Error(
      "SUPABASE_URL or SUPABASE_SERVICE_ROLE_KEY is missing in Edge Function Secrets."
    );
  }

  const resp = await fetch(`${baseUrl}/auth/v1/user`, {
    method: "GET",
    headers: {
      apikey: apiKey,
      Authorization: `Bearer ${accessToken}`,
    },
  });

  const user = (await resp.json().catch(() => ({}))) as {
    id?: string;
    email?: string;
    user_metadata?: Record<string, unknown>;
    app_metadata?: Record<string, unknown>;
    msg?: string;
    message?: string;
    error_description?: string;
  };

  if (!resp.ok || !user.id) {
    throw new Error(
      user.error_description ||
        user.msg ||
        user.message ||
        `Supabase token verification failed (HTTP ${resp.status})`
    );
  }

  const meta = user.user_metadata || {};
  const name =
    (typeof meta.full_name === "string" && meta.full_name) ||
    (typeof meta.name === "string" && meta.name) ||
    null;

  return {
    uid: user.id,
    email: typeof user.email === "string" ? user.email : null,
    name,
    roleClaim: user.app_metadata?.role,
  };
}

export interface SupabaseDoc<T = Record<string, unknown>> {
  id: string;
  path: string;
  exists: boolean;
  updateTime?: string;
  data: T;
  timestamps: Record<string, number | null>;
}

export class SupabaseConflictError extends Error {
  readonly isConflict = true;
  constructor(message: string) {
    super(message);
  }
}

export function newAutoId(): string {
  const chars =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789";
  const bytes = new Uint8Array(20);
  crypto.getRandomValues(bytes);
  let out = "";
  for (let i = 0; i < bytes.length; i++) {
    out += chars[bytes[i] % chars.length];
  }
  return out;
}

// =========================================================================
// COLLECTION & FIELD TRANSLATION (Edge CamelCase <-> Postgres snake_case)
// =========================================================================

interface TableSpec {
  table: string;
  pk: string;
}

const COLLECTION_TABLE_MAP: Record<string, TableSpec> = {
  users: { table: "profiles", pk: "id" },
  profiles: { table: "profiles", pk: "id" },
  private_user_settings: { table: "private_user_settings", pk: "user_id" },
  deletion_requests: { table: "deletion_requests", pk: "user_id" },
  follows: { table: "follows", pk: "id" },
  followRequests: { table: "follow_requests", pk: "id" },
  userBlocks: { table: "user_blocks", pk: "id" },
  posts: { table: "posts", pk: "id" },
  postLikes: { table: "post_likes", pk: "id" },
  postComments: { table: "post_comments", pk: "id" },
  savedPosts: { table: "saved_posts", pk: "id" },
  hashtags: { table: "hashtags", pk: "tag" },
  moderationReports: { table: "moderation_reports", pk: "id" },
  reports: { table: "moderation_reports", pk: "id" },
  moderationActions: { table: "moderation_actions", pk: "id" },
  appeals: { table: "moderation_appeals", pk: "id" },
  moderationAppeals: { table: "moderation_appeals", pk: "id" },
  reels: { table: "reels", pk: "id" },
  reelLikes: { table: "reel_likes", pk: "id" },
  reelComments: { table: "reel_comments", pk: "id" },
  stories: { table: "stories", pk: "id" },
  storyViews: { table: "story_views", pk: "id" },
  closeFriends: { table: "close_friends", pk: "id" },
  notes: { table: "notes", pk: "id" },
  voiceNotes: { table: "voice_notes", pk: "id" },
  creatorDrafts: { table: "creator_drafts", pk: "id" },
  conversations: { table: "conversations", pk: "id" },
  conversationParticipants: { table: "conversation_participants", pk: "id" },
  chatMessages: { table: "chat_messages", pk: "id" },
  userPresence: { table: "user_presence", pk: "uid" },
  callSessions: { table: "call_sessions", pk: "id" },
  callSignals: { table: "call_signals", pk: "id" },
  notifications: { table: "notifications", pk: "id" },
  deviceTokens: { table: "device_tokens", pk: "id" },
  tournaments: { table: "tournaments", pk: "id" },
  tournamentRegistrations: { table: "tournament_registrations", pk: "id" },
  tournamentGroups: { table: "tournament_groups", pk: "id" },
  tournamentFixtures: { table: "tournament_fixtures", pk: "id" },
  tournamentMatches: { table: "tournament_matches", pk: "id" },
  matchSubmissions: { table: "match_submissions", pk: "id" },
  matchDisputes: { table: "match_disputes", pk: "id" },
  tournamentStandings: { table: "tournament_standings", pk: "id" },
  tournamentAuditLogs: { table: "tournament_audit_logs", pk: "id" },
  tournamentAnnouncements: { table: "tournament_announcements", pk: "id" },
  adminRoles: { table: "admin_roles", pk: "uid" },
  adminPermissions: { table: "admin_permissions", pk: "role_key" },
  adminAuditLogs: { table: "admin_audit_logs", pk: "id" },
  adminUserNotes: { table: "admin_user_notes", pk: "id" },
  userRestrictions: { table: "user_restrictions", pk: "id" },
  platformConfig: { table: "platform_config", pk: "id" },
  walletAccounts: { table: "wallet_accounts", pk: "uid" },
  walletIdempotencyKeys: { table: "wallet_idempotency_keys", pk: "key" },
  financialTransactions: { table: "financial_transactions", pk: "id" },
  walletLedger: { table: "wallet_ledger", pk: "id" },
  refundRequests: { table: "refund_requests", pk: "id" },
  paymentCallbacks: { table: "payment_callbacks", pk: "id" },
  financialReports: { table: "financial_reports", pk: "id" },
  monetizationConfig: { table: "monetization_config", pk: "id" },
  creatorMonetizationProfiles: { table: "creator_monetization_profiles", pk: "uid" },
  videoViewEvents: { table: "video_view_events", pk: "id" },
  virtualGifts: { table: "virtual_gifts", pk: "id" },
  rewardCompetitions: { table: "reward_competitions", pk: "id" },
  rewardEntries: { table: "reward_entries", pk: "id" },
  rewardVotes: { table: "reward_votes", pk: "id" },
  creatorReferrals: { table: "creator_referrals", pk: "id" },
  withdrawalRequests: { table: "withdrawal_requests", pk: "id" },
  creatorEarningsLedger: { table: "creator_earnings_ledger", pk: "id" },
  adRevenueCycles: { table: "ad_revenue_cycles", pk: "id" },
};

const SPECIAL_TO_SNAKE: Record<string, string> = {
  photoURL: "photo_url",
  validViews30d: "valid_views_30d",
  flaggedViews30d: "flagged_views_30d",
  minValidViews30d: "min_valid_views_30d",
  minOriginalVideos30d: "min_original_videos_30d",
  originalVideos30d: "original_videos_30d",
};

const SPECIAL_TO_CAMEL: Record<string, string> = {
  photo_url: "photoURL",
  valid_views_30d: "validViews30d",
  flagged_views_30d: "flaggedViews30d",
  min_valid_views_30d: "minValidViews30d",
  min_original_videos_30d: "minOriginalVideos30d",
  original_videos_30d: "originalVideos30d",
};

function toSnakeKey(key: string): string {
  if (SPECIAL_TO_SNAKE[key]) return SPECIAL_TO_SNAKE[key];
  return key.replace(/([a-z0-9])([A-Z])/g, "$1_$2").toLowerCase();
}

function toCamelKey(col: string): string {
  if (SPECIAL_TO_CAMEL[col]) return SPECIAL_TO_CAMEL[col];
  return col.replace(/_([a-z0-9])/g, (_, ch: string) => ch.toUpperCase());
}

function resolveCollectionSpec(collectionId: string): TableSpec {
  return (
    COLLECTION_TABLE_MAP[collectionId] || {
      table: toSnakeKey(collectionId),
      pk: "id",
    }
  );
}

interface ResolvedDoc {
  table: string;
  pk: string;
  id: string;
  path: string;
  extraColumns: Record<string, unknown>;
}

function resolveDocPath(docPath: string): ResolvedDoc {
  const clean = docPath.replace(/^\/+/, "");
  const parts = clean.split("/").filter(Boolean);

  if (parts.length === 4 && parts[0] === "users" && parts[2] === "private" && parts[3] === "settings") {
    return {
      table: "private_user_settings",
      pk: "user_id",
      id: parts[1],
      path: clean,
      extraColumns: { user_id: parts[1] },
    };
  }
  if (parts.length === 4 && parts[0] === "users" && parts[2] === "notifications") {
    return {
      table: "notifications",
      pk: "id",
      id: parts[3],
      path: clean,
      extraColumns: { recipient_id: parts[1], id: parts[3] },
    };
  }
  if (parts.length === 4 && parts[0] === "posts" && parts[2] === "comments") {
    return {
      table: "post_comments",
      pk: "id",
      id: parts[3],
      path: clean,
      extraColumns: { post_id: parts[1] },
    };
  }
  if (parts.length === 2) {
    const spec = resolveCollectionSpec(parts[0]);
    const extra: Record<string, unknown> = { [spec.pk]: parts[1] };
    if (spec.table === "profiles") extra.uid = parts[1];
    return {
      table: spec.table,
      pk: spec.pk,
      id: parts[1],
      path: clean,
      extraColumns: extra,
    };
  }

  const col = parts[parts.length - 2] || "unknown";
  const docId = parts[parts.length - 1] || "";
  const spec = resolveCollectionSpec(col);
  return {
    table: spec.table,
    pk: spec.pk,
    id: docId,
    path: clean,
    extraColumns: { [spec.pk]: docId },
  };
}

function encodeValueForPostgres(val: unknown): unknown {
  if (val === SERVER_TIMESTAMP_TOKEN) return new Date().toISOString();
  if (val instanceof Date) return val.toISOString();
  if (val === undefined) return undefined;
  return val;
}

function encodeRowForPostgres(
  data: Record<string, unknown>,
  extraColumns: Record<string, unknown>,
  table: string
): Record<string, unknown> {
  const row: Record<string, unknown> = { ...extraColumns };
  for (const [k, v] of Object.entries(data)) {
    const encoded = encodeValueForPostgres(v);
    if (encoded !== undefined) {
      let column = toSnakeKey(k);
      if (table === "notifications") {
        if (k === "uid") column = "recipient_id";
        else if (k === "notificationId") column = "id";
        else if (k === "category") column = "type";
        else if (k === "actorUid") column = "actor_id";
      }
      row[column] = encoded;
    }
  }
  return row;
}

const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/;

function decodeRow(
  raw: Record<string, unknown>,
  table: string,
  pk: string,
  pathPrefix: string
): SupabaseDoc {
  const id = String(raw[pk] ?? raw.id ?? "");
  const data: Record<string, unknown> = {};
  const timestamps: Record<string, number | null> = {};

  for (const [col, val] of Object.entries(raw)) {
    const camel = toCamelKey(col);
    if (typeof val === "string" && ISO_DATE_RE.test(val)) {
      const ms = Date.parse(val);
      const parsed = Number.isNaN(ms) ? null : ms;
      timestamps[camel] = parsed;
      data[camel] = parsed;
    } else {
      data[camel] = val;
    }
  }

  if (!data.id && id) data.id = id;
  if (table === "profiles" && !data.uid && id) data.uid = id;

  return {
    id,
    path: `${pathPrefix}/${id}`,
    exists: true,
    updateTime: typeof raw.updated_at === "string" ? raw.updated_at : undefined,
    data,
    timestamps,
  };
}

function formatPostgrestValue(val: unknown): string {
  if (val instanceof Date) return val.toISOString();
  if (val === null) return "null";
  return String(val);
}

// =========================================================================
// PUBLIC DOCUMENT & QUERY API
// =========================================================================

export async function getDoc(docPath: string): Promise<SupabaseDoc> {
  const resolved = resolveDocPath(docPath);
  const url = `${getSupabaseUrl()}/rest/v1/${resolved.table}?${resolved.pk}=eq.${encodeURIComponent(
    resolved.id
  )}&limit=1`;
  const resp = await fetch(url, {
    method: "GET",
    headers: getServiceRoleHeaders(),
  });
  if (!resp.ok) {
    const errText = await resp.text().catch(() => "");
    throw new Error(errText || `Supabase getDoc HTTP ${resp.status}`);
  }
  const rows = (await resp.json().catch(() => [])) as Array<Record<string, unknown>>;
  if (!Array.isArray(rows) || rows.length === 0) {
    return {
      id: resolved.id,
      path: resolved.path,
      exists: false,
      data: {},
      timestamps: {},
    };
  }
  return decodeRow(rows[0], resolved.table, resolved.pk, resolved.table);
}

export interface CommitWrite {
  docPath: string;
  data?: Record<string, unknown>;
  merge?: boolean;
  updateMask?: string[];
  increments?: Record<string, number>;
  precondition?: { exists?: boolean; updateTime?: string };
}

async function applyIncrementDeltas(
  resolved: ResolvedDoc,
  increments: Record<string, number>,
  row: Record<string, unknown>
): Promise<void> {
  const current = await getDoc(resolved.path);
  for (const [field, delta] of Object.entries(increments)) {
    const snake = toSnakeKey(field);
    const curVal = Number(current.data[field] ?? 0);
    row[snake] = curVal + delta;
  }
}

export async function commitWrites(writes: CommitWrite[]): Promise<void> {
  if (writes.length === 0) return;

  for (const w of writes) {
    const resolved = resolveDocPath(w.docPath);
    const row = encodeRowForPostgres(w.data || {}, resolved.extraColumns, resolved.table);
    if (w.increments && Object.keys(w.increments).length > 0) {
      await applyIncrementDeltas(resolved, w.increments, row);
    }

    const pre = w.precondition;
    if (pre?.exists === false) {
      // Strictly create new row — fail with SupabaseConflictError on duplicate PK
      const url = `${getSupabaseUrl()}/rest/v1/${resolved.table}`;
      const resp = await fetch(url, {
        method: "POST",
        headers: getServiceRoleHeaders({ Prefer: "return=minimal" }),
        body: JSON.stringify(row),
      });
      if (!resp.ok) {
        const errBody = await resp.text().catch(() => "");
        if (resp.status === 409 || errBody.includes("23505")) {
          throw new SupabaseConflictError(errBody || "Document already exists");
        }
        throw new Error(errBody || `Supabase insert HTTP ${resp.status}`);
      }
      continue;
    }

    if (pre?.updateTime) {
      const url = `${getSupabaseUrl()}/rest/v1/${resolved.table}?${resolved.pk}=eq.${encodeURIComponent(
        resolved.id
      )}&updated_at=eq.${encodeURIComponent(pre.updateTime)}`;
      const resp = await fetch(url, {
        method: "PATCH",
        headers: getServiceRoleHeaders({ Prefer: "return=representation" }),
        body: JSON.stringify(row),
      });
      const text = await resp.text().catch(() => "");
      if (!resp.ok) {
        if (resp.status === 409 || resp.status === 412) {
          throw new SupabaseConflictError(text || "Precondition failed");
        }
        throw new Error(text || `Supabase conditional update HTTP ${resp.status}`);
      }
      const updated = JSON.parse(text || "[]") as unknown[];
      if (!Array.isArray(updated) || updated.length === 0) {
        throw new SupabaseConflictError("Concurrent modification detected");
      }
      continue;
    }

    if (pre?.exists === true) {
      const url = `${getSupabaseUrl()}/rest/v1/${resolved.table}?${resolved.pk}=eq.${encodeURIComponent(
        resolved.id
      )}`;
      const resp = await fetch(url, {
        method: "PATCH",
        headers: getServiceRoleHeaders({ Prefer: "return=representation" }),
        body: JSON.stringify(row),
      });
      const text = await resp.text().catch(() => "");
      if (!resp.ok) {
        throw new Error(text || `Supabase update HTTP ${resp.status}`);
      }
      const updated = JSON.parse(text || "[]") as unknown[];
      if (!Array.isArray(updated) || updated.length === 0) {
        throw new SupabaseConflictError(`Target document '${resolved.path}' does not exist`);
      }
      continue;
    }

    // Default upsert (creates if missing, merges supplied columns on conflict)
    const url = `${getSupabaseUrl()}/rest/v1/${resolved.table}?on_conflict=${encodeURIComponent(
      resolved.pk
    )}`;
    const resp = await fetch(url, {
      method: "POST",
      headers: getServiceRoleHeaders({
        Prefer: "resolution=merge-duplicates,return=minimal",
      }),
      body: JSON.stringify(row),
    });
    if (!resp.ok) {
      const errText = await resp.text().catch(() => "");
      if (resp.status === 409) {
        throw new SupabaseConflictError(errText || "Conflict during upsert");
      }
      throw new Error(errText || `Supabase upsert HTTP ${resp.status}`);
    }
  }
}

export async function setDoc(
  docPath: string,
  data: Record<string, unknown>,
  options: { merge?: boolean } = {}
): Promise<void> {
  await commitWrites([
    {
      docPath,
      data,
      merge: Boolean(options.merge),
    },
  ]);
}

export async function updateDoc(
  docPath: string,
  data: Record<string, unknown>
): Promise<void> {
  await commitWrites([
    {
      docPath,
      data,
      merge: true,
      precondition: { exists: true },
    },
  ]);
}

export async function deleteDoc(docPath: string): Promise<void> {
  const resolved = resolveDocPath(docPath);
  const url = `${getSupabaseUrl()}/rest/v1/${resolved.table}?${resolved.pk}=eq.${encodeURIComponent(
    resolved.id
  )}`;
  await fetch(url, {
    method: "DELETE",
    headers: getServiceRoleHeaders(),
  });
}

export type QueryOp =
  | "EQUAL"
  | "NOT_EQUAL"
  | "LESS_THAN"
  | "LESS_THAN_OR_EQUAL"
  | "GREATER_THAN"
  | "GREATER_THAN_OR_EQUAL"
  | "ARRAY_CONTAINS"
  | "IN";

export interface QueryFilter {
  field: string;
  op: QueryOp;
  value: unknown;
}

function buildPostgrestQueryParams(params: {
  filters?: QueryFilter[];
  orderBy?: Array<{ field: string; direction?: "ASCENDING" | "DESCENDING" }>;
  limit?: number;
  parentUidFilter?: string;
}): URLSearchParams {
  const qs = new URLSearchParams();
  if (params.parentUidFilter) {
    qs.append("uid", `eq.${params.parentUidFilter}`);
  }
  for (const f of params.filters || []) {
    const col = toSnakeKey(f.field);
    switch (f.op) {
      case "EQUAL":
        qs.append(col, f.value === null ? "is.null" : `eq.${formatPostgrestValue(f.value)}`);
        break;
      case "NOT_EQUAL":
        qs.append(col, f.value === null ? "not.is.null" : `neq.${formatPostgrestValue(f.value)}`);
        break;
      case "LESS_THAN":
        qs.append(col, `lt.${formatPostgrestValue(f.value)}`);
        break;
      case "LESS_THAN_OR_EQUAL":
        qs.append(col, `lte.${formatPostgrestValue(f.value)}`);
        break;
      case "GREATER_THAN":
        qs.append(col, `gt.${formatPostgrestValue(f.value)}`);
        break;
      case "GREATER_THAN_OR_EQUAL":
        qs.append(col, `gte.${formatPostgrestValue(f.value)}`);
        break;
      case "ARRAY_CONTAINS":
        qs.append(col, `cs.{${formatPostgrestValue(f.value)}}`);
        break;
      case "IN": {
        const arr = Array.isArray(f.value) ? f.value : [f.value];
        const joined = arr.map((item) => formatPostgrestValue(item)).join(",");
        qs.append(col, `in.(${joined})`);
        break;
      }
    }
  }
  if (params.orderBy && params.orderBy.length > 0) {
    const orderExpr = params.orderBy
      .map((o) => {
        const col = toSnakeKey(o.field);
        const dir = o.direction === "DESCENDING" ? "desc" : "asc";
        return `${col}.${dir}`;
      })
      .join(",");
    qs.set("order", orderExpr);
  }
  if (params.limit && params.limit > 0) {
    qs.set("limit", String(params.limit));
  }
  return qs;
}

export async function runQuery(params: {
  collectionId: string;
  parentDocPath?: string;
  filters?: QueryFilter[];
  orderBy?: Array<{ field: string; direction?: "ASCENDING" | "DESCENDING" }>;
  limit?: number;
}): Promise<SupabaseDoc[]> {
  const spec = resolveCollectionSpec(params.collectionId);
  let parentUidFilter: string | undefined;
  if (params.parentDocPath && params.parentDocPath.startsWith("users/")) {
    parentUidFilter = params.parentDocPath.split("/")[1];
  }
  const qs = buildPostgrestQueryParams({
    filters: params.filters,
    orderBy: params.orderBy,
    limit: params.limit,
    parentUidFilter,
  });
  const url = `${getSupabaseUrl()}/rest/v1/${spec.table}?${qs.toString()}`;
  const resp = await fetch(url, {
    method: "GET",
    headers: getServiceRoleHeaders(),
  });
  const rows = (await resp.json().catch(() => [])) as Array<Record<string, unknown>>;
  if (!resp.ok) {
    const msg = (rows as unknown as { message?: string })?.message;
    throw new Error(msg || `Supabase runQuery HTTP ${resp.status}`);
  }
  return rows.map((r) => decodeRow(r, spec.table, spec.pk, params.collectionId));
}

export async function countQuery(params: {
  collectionId: string;
  filters?: QueryFilter[];
}): Promise<number> {
  const spec = resolveCollectionSpec(params.collectionId);
  const qs = buildPostgrestQueryParams({ filters: params.filters });
  qs.set("select", spec.pk);
  const url = `${getSupabaseUrl()}/rest/v1/${spec.table}?${qs.toString()}`;
  const resp = await fetch(url, {
    method: "HEAD",
    headers: getServiceRoleHeaders({ Prefer: "count=exact" }),
  });
  if (!resp.ok) return 0;
  const contentRange = resp.headers.get("content-range") || "";
  const slashIdx = contentRange.lastIndexOf("/");
  if (slashIdx >= 0) {
    const parsed = Number(contentRange.slice(slashIdx + 1));
    return Number.isFinite(parsed) ? parsed : 0;
  }
  return 0;
}

// =========================================================================
// NOTIFICATION PERSISTENCE HELPER
// =========================================================================

export type NotificationCategoryWire =
  | "message"
  | "message_request"
  | "call"
  | "follow_request"
  | "social"
  | "tournament"
  | "admin_alert"
  | "moderation"
  | "account_restriction"
  | "wallet"
  | "payment"
  | "refund"
  | "creator_rewards"
  | "gift"
  | "withdrawal";

export async function dispatchUserNotification(params: {
  recipientUid: string;
  eventId: string;
  category: NotificationCategoryWire;
  title: string;
  body: string;
  actorUid: string;
  actorName: string;
  conversationId?: string;
  callId?: string;
  tournamentId?: string;
  matchId?: string;
  referenceId?: string;
  deepLink?: string;
}): Promise<void> {
  const {
    recipientUid,
    eventId,
    category,
    title,
    body,
    actorUid,
    actorName,
    conversationId,
    callId,
    tournamentId,
    matchId,
    referenceId,
    deepLink,
  } = params;

  await setDoc(
    `notifications/${eventId}`,
    {
      notificationId: eventId,
      uid: recipientUid,
      category,
      title,
      body,
      actorUid,
      actorName,
      conversationId: conversationId ?? null,
      callId: callId ?? null,
      tournamentId: tournamentId ?? null,
      matchId: matchId ?? null,
      referenceId: referenceId ?? null,
      deepLink: deepLink ?? null,
      isRead: false,
      isSyntheticLocal: false,
      createdAt: serverTimestamp(),
    },
    { merge: true }
  );
}
