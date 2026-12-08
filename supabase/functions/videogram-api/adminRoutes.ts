import {
  commitWrites,
  countQuery,
  dispatchUserNotification,
  getDoc,
  getServiceRoleHeaders,
  getSupabaseUrl,
  newAutoId,
  runQuery,
  serverTimestamp,
  setDoc,
  timestampMillis,
} from "./supabaseRest.ts";
import {
  jsonResponse,
  normalizeRoleKey,
  readJsonBody,
  requireStaffPermission,
  ROLE_PERMISSION_MATRIX,
  roleHasPermission,
  verifyAuthenticatedContext,
  writeAdminAuditLog,
} from "./rbac.ts";
import { isGatewayConfigured, isWalletPaymentsEnabled } from "./walletAndMpesa.ts";

// =========================================================================
// ACCESS PROFILE, STAFF ROLES & AUDIT LOGS
// =========================================================================

export async function handleAdminGetMyAccessProfile(req: Request): Promise<Response> {
  const auth = await verifyAuthenticatedContext(req);
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  return jsonResponse({
    uid: ctx.uid,
    role: ctx.role,
    isStaff: ctx.role !== "user",
    permissions: ROLE_PERMISSION_MATRIX[ctx.role] || [],
    accountStatus: ctx.accountStatus,
  });
}

export async function handleAdminAssignRole(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "roles.manage");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    targetUid?: string;
    newRole?: string;
    reason?: string;
  }>(req);
  const targetUid = String(body.targetUid || "").trim();
  const reason = String(body.reason || "").trim();
  const requestedRole = normalizeRoleKey(body.newRole);

  if (!targetUid || !body.newRole || reason.length < 5) {
    return jsonResponse(
      { error: "targetUid, newRole, and an audit reason (>= 5 characters) are required." },
      400
    );
  }

  const targetDoc = await getDoc(`users/${targetUid}`);
  if (!targetDoc.exists) {
    return jsonResponse({ error: "Target user profile not found." }, 404);
  }

  if (targetUid === ctx.uid && requestedRole !== "super_admin") {
    const admins = await runQuery({
      collectionId: "adminRoles",
      filters: [
        { field: "role", op: "EQUAL", value: "super_admin" },
        { field: "active", op: "EQUAL", value: true },
      ],
      limit: 2,
    });
    if (admins.length <= 1) {
      return jsonResponse({ error: "Cannot demote the last active Super Admin." }, 400);
    }
  }

  const prevRoleDoc = await getDoc(`adminRoles/${targetUid}`);
  const previousRole = normalizeRoleKey(prevRoleDoc.data.role);
  const targetData = targetDoc.data;

  await commitWrites([
    {
      docPath: `adminRoles/${targetUid}`,
      data:
        requestedRole === "user"
          ? {
              uid: targetUid,
              username: String(targetData.username || ""),
              fullName: String(targetData.fullName || ""),
              role: "user",
              active: false,
              permissions: [],
              assignedByUid: ctx.uid,
              assignedByName: ctx.displayName,
              reason: reason.slice(0, 300),
              updatedAt: serverTimestamp(),
            }
          : {
              uid: targetUid,
              username: String(targetData.username || ""),
              fullName: String(targetData.fullName || ""),
              role: requestedRole,
              active: true,
              permissions: Array.from(ROLE_PERMISSION_MATRIX[requestedRole]),
              assignedByUid: ctx.uid,
              assignedByName: ctx.displayName,
              reason: reason.slice(0, 300),
              updatedAt: serverTimestamp(),
            },
      merge: true,
    },
    {
      docPath: `adminPermissions/${requestedRole}`,
      data: {
        roleKey: requestedRole,
        permissions: Array.from(ROLE_PERMISSION_MATRIX[requestedRole]),
        updatedAt: serverTimestamp(),
      },
      merge: true,
    },
    {
      docPath: `users/${targetUid}`,
      data: {
        role: requestedRole,
        updatedAt: serverTimestamp(),
      },
      merge: true,
      precondition: { exists: true },
    },
  ]);

  const auditLogId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: "ROLE_ASSIGNED",
    category: "roles",
    targetCollection: "adminRoles",
    targetId: targetUid,
    targetUid,
    reason,
    beforeSummary: { role: previousRole },
    afterSummary: { role: requestedRole },
  });

  await dispatchUserNotification({
    recipientUid: targetUid,
    eventId: `role_change_${auditLogId}`,
    category: "admin_alert",
    title: "Staff Role Updated",
    body: `Your VideoGram role is now ${requestedRole.replace(/_/g, " ")}. Refresh if permissions do not appear immediately.`,
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    referenceId: auditLogId,
    deepLink: "videogram://admin",
  }).catch(() => undefined);

  return jsonResponse({ targetUid, previousRole, newRole: requestedRole, auditLogId });
}

export async function handleAdminListStaffAndAuditLogs(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "audit.view");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{ category?: string; limit?: number }>(req);
  const limitCount = Math.min(Math.max(Number(body.limit || 50), 10), 100);

  const staffDocs = roleHasPermission(ctx.role, "roles.view")
    ? await runQuery({
        collectionId: "adminRoles",
        filters: [{ field: "active", op: "EQUAL", value: true }],
        limit: 50,
      })
    : [];

  let categoryFilter: string | null = null;
  if (body.category && body.category !== "all") {
    categoryFilter = body.category;
  } else if (ctx.role === "moderator") {
    categoryFilter = "moderation";
  } else if (ctx.role === "finance_admin") {
    categoryFilter = "finance";
  }

  const logDocs = await runQuery({
    collectionId: "adminAuditLogs",
    filters: categoryFilter
      ? [{ field: "category", op: "EQUAL", value: categoryFilter }]
      : undefined,
    orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
    limit: limitCount,
  });

  return jsonResponse({
    staff: staffDocs.map((d) => d.data),
    auditLogs: logDocs.map((d) => ({
      ...d.data,
      logId: d.data.logId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
  });
}

// =========================================================================
// DASHBOARD OVERVIEW & USER MANAGEMENT
// =========================================================================

type DateRangeKey = "24h" | "7d" | "30d" | "all";

function rangeCutoffDate(range: DateRangeKey): Date | null {
  const now = Date.now();
  switch (range) {
    case "24h":
      return new Date(now - 24 * 60 * 60 * 1000);
    case "7d":
      return new Date(now - 7 * 24 * 60 * 60 * 1000);
    case "30d":
      return new Date(now - 30 * 24 * 60 * 60 * 1000);
    default:
      return null;
  }
}

export async function handleAdminGetDashboardOverview(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "dashboard.view");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{ dateRange?: DateRangeKey; range?: DateRangeKey }>(req);
  const rawRange = body.dateRange ?? body.range;
  const range: DateRangeKey =
    rawRange === "24h" || rawRange === "7d" || rawRange === "30d" || rawRange === "all"
      ? rawRange
      : "7d";
  const cutoffDate = rangeCutoffDate(range);
  const nowDate = new Date();

  const [
    totalUsers,
    activeUsers,
    suspendedUsers,
    verifiedUsers,
    postsCount,
    reelsCount,
    storiesCount,
    activeStoriesCount,
    pendingReports,
    underReviewReports,
    resolvedReports,
    openAppeals,
    totalTournaments,
    ongoingTournaments,
    openDisputes,
    tournamentRegistrations,
    walletDocs,
    recentTxDocs,
    pendingRefundsCount,
    recentAuditDocs,
    platformConfigDoc,
    chartPostsDocs,
    chartReportsDocs,
  ] = await Promise.all([
    countQuery({ collectionId: "users" }),
    countQuery({
      collectionId: "users",
      filters: [{ field: "accountStatus", op: "EQUAL", value: "active" }],
    }),
    countQuery({
      collectionId: "users",
      filters: [{ field: "accountStatus", op: "EQUAL", value: "suspended" }],
    }),
    countQuery({
      collectionId: "users",
      filters: [{ field: "verifiedBadge", op: "EQUAL", value: true }],
    }),
    countQuery({
      collectionId: "posts",
      filters: cutoffDate
        ? [{ field: "createdAt", op: "GREATER_THAN_OR_EQUAL", value: cutoffDate }]
        : undefined,
    }),
    countQuery({
      collectionId: "reels",
      filters: cutoffDate
        ? [{ field: "createdAt", op: "GREATER_THAN_OR_EQUAL", value: cutoffDate }]
        : undefined,
    }),
    countQuery({
      collectionId: "stories",
      filters: cutoffDate
        ? [{ field: "createdAt", op: "GREATER_THAN_OR_EQUAL", value: cutoffDate }]
        : undefined,
    }),
    countQuery({
      collectionId: "stories",
      filters: [
        { field: "status", op: "EQUAL", value: "active" },
        { field: "expiresAt", op: "GREATER_THAN", value: nowDate },
      ],
    }),
    countQuery({
      collectionId: "moderationReports",
      filters: [{ field: "status", op: "EQUAL", value: "pending_review" }],
    }),
    countQuery({
      collectionId: "moderationReports",
      filters: [{ field: "status", op: "EQUAL", value: "under_review" }],
    }),
    countQuery({
      collectionId: "moderationReports",
      filters: [{ field: "status", op: "IN", value: ["action_taken", "dismissed"] }],
    }),
    countQuery({
      collectionId: "appeals",
      filters: [{ field: "status", op: "IN", value: ["submitted", "under_review"] }],
    }),
    countQuery({ collectionId: "tournaments" }),
    countQuery({
      collectionId: "tournaments",
      filters: [{ field: "status", op: "EQUAL", value: "ongoing" }],
    }),
    countQuery({
      collectionId: "matchDisputes",
      filters: [{ field: "status", op: "IN", value: ["open", "under_review", "appealed"] }],
    }),
    countQuery({ collectionId: "tournamentRegistrations" }),
    runQuery({ collectionId: "walletAccounts", limit: 300 }),
    runQuery({
      collectionId: "financialTransactions",
      filters: cutoffDate
        ? [{ field: "createdAt", op: "GREATER_THAN_OR_EQUAL", value: cutoffDate }]
        : undefined,
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 250,
    }),
    countQuery({
      collectionId: "refundRequests",
      filters: [{ field: "status", op: "IN", value: ["requested", "under_review"] }],
    }),
    runQuery({
      collectionId: "adminAuditLogs",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 15,
    }),
    getDoc("platformConfig/global"),
    runQuery({
      collectionId: "posts",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 150,
    }),
    runQuery({
      collectionId: "moderationReports",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 150,
    }),
  ]);

  let totalAvailableMinorUnits = 0;
  let totalPendingMinorUnits = 0;
  let activeWalletsCount = 0;
  for (const w of walletDocs) {
    totalAvailableMinorUnits += Number(w.data.availableMinorUnits || 0);
    totalPendingMinorUnits += Number(w.data.pendingMinorUnits || 0);
    if (w.data.status === "active") activeWalletsCount += 1;
  }

  let completedTxCount = 0;
  let pendingTxCount = 0;
  let failedTxCount = 0;
  let completedVolumeMinorUnits = 0;

  const days = range === "24h" ? 1 : range === "30d" ? 14 : 7;
  const dayBuckets: Array<{
    label: string;
    dateKey: string;
    reports: number;
    transactions: number;
    content: number;
  }> = [];
  const bucketMap = new Map<string, number>();
  for (let i = days - 1; i >= 0; i--) {
    const d = new Date(Date.now() - i * 24 * 60 * 60 * 1000);
    const key = d.toISOString().slice(0, 10);
    const label = `${d.getUTCMonth() + 1}/${d.getUTCDate()}`;
    bucketMap.set(key, dayBuckets.length);
    dayBuckets.push({ label, dateKey: key, reports: 0, transactions: 0, content: 0 });
  }

  for (const tx of recentTxDocs) {
    const st = String(tx.data.status || "");
    if (st === "completed") {
      completedTxCount += 1;
      completedVolumeMinorUnits += Number(tx.data.amountMinorUnits || 0);
    } else if (st === "pending") {
      pendingTxCount += 1;
    } else if (st === "failed" || st === "timed_out") {
      failedTxCount += 1;
    }
    const ms = tx.timestamps.createdAt;
    if (ms) {
      const idx = bucketMap.get(new Date(ms).toISOString().slice(0, 10));
      if (idx !== undefined) dayBuckets[idx].transactions += 1;
    }
  }
  for (const p of chartPostsDocs) {
    const ms = p.timestamps.createdAt;
    if (ms) {
      const idx = bucketMap.get(new Date(ms).toISOString().slice(0, 10));
      if (idx !== undefined) dayBuckets[idx].content += 1;
    }
  }
  for (const r of chartReportsDocs) {
    const ms = r.timestamps.createdAt;
    if (ms) {
      const idx = bucketMap.get(new Date(ms).toISOString().slice(0, 10));
      if (idx !== undefined) dayBuckets[idx].reports += 1;
    }
  }

  const gatewayConfigured = isGatewayConfigured();
  const features = (platformConfigDoc.data.features || {}) as Record<string, unknown>;
  const walletEnabledFlag = isWalletPaymentsEnabled(features.walletEnabled);

  return jsonResponse({
    range,
    generatedAtMillis: Date.now(),
    users: {
      total: totalUsers,
      active: activeUsers,
      suspended: suspendedUsers,
      verified: verifiedUsers,
    },
    content: {
      posts: postsCount,
      reels: reelsCount,
      stories: storiesCount,
      activeStories: activeStoriesCount,
    },
    moderation: {
      pendingReports,
      underReviewReports,
      resolvedReports,
      openAppeals,
    },
    tournaments: {
      total: totalTournaments,
      ongoing: ongoingTournaments,
      openDisputes,
      registrations: tournamentRegistrations,
    },
    walletSummary: {
      walletsCount: walletDocs.length,
      activeWalletsCount,
      totalAvailableMinorUnits: roleHasPermission(ctx.role, "finance.view")
        ? totalAvailableMinorUnits
        : 0,
      totalPendingMinorUnits: roleHasPermission(ctx.role, "finance.view")
        ? totalPendingMinorUnits
        : 0,
      completedTxCount,
      pendingTxCount,
      failedTxCount,
      pendingRefundsCount,
      completedVolumeMinorUnits: roleHasPermission(ctx.role, "finance.view")
        ? completedVolumeMinorUnits
        : 0,
      currency: "KES",
    },
    dailySeries: dayBuckets,
    recentAuditLogs: recentAuditDocs.map((d) => ({
      ...d.data,
      logId: d.data.logId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    systemHealth: [
      {
        serviceId: "postgres",
        name: "Supabase Postgres Database",
        status: "healthy",
        detail: "Postgres RLS & PostgREST queries active.",
      },
      {
        serviceId: "edge_api",
        name: "Supabase Edge API",
        status: "healthy",
        detail: "RBAC, Moderation & Wallet endpoints operational.",
      },
      {
        serviceId: "storage",
        name: "Supabase Media Storage",
        status: "healthy",
        detail: "Public bucket storage for posts, reels, stories, avatars & chats.",
      },
      {
        serviceId: "mpesa_gateway",
        name: "M-Pesa STK Gateway",
        status: gatewayConfigured && walletEnabledFlag ? "healthy" : "pending_config",
        detail: gatewayConfigured
          ? walletEnabledFlag
            ? "M-Pesa STK gateway active with automated verification."
            : "Payment credentials set; wallet payments currently paused by admin."
          : "Requires MPESA_CHANNEL_ID and Basic Auth credentials on server.",
      },
    ],
  });
}

export async function handleAdminSearchUsers(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "users.search");
  if (auth.error) return auth.error;

  const body = await readJsonBody<{
    query?: string;
    statusFilter?: string;
    roleFilter?: string;
    limit?: number;
  }>(req);

  const q = String(body.query || "").trim().toLowerCase().replace(/^@/, "");
  const limitCount = Math.min(Math.max(Number(body.limit || 40), 5), 80);

  const docs = await runQuery({
    collectionId: "users",
    filters:
      body.statusFilter && body.statusFilter !== "all"
        ? [{ field: "accountStatus", op: "EQUAL", value: body.statusFilter }]
        : undefined,
    orderBy: [{ field: "updatedAt", direction: "DESCENDING" }],
    limit: 120,
  });

  let users = docs.map((d) => ({
    uid: String(d.data.uid || d.id),
    username: String(d.data.username || ""),
    fullName: String(d.data.fullName || ""),
    photoURL: (d.data.photoURL as string) || null,
    accountVisibility: String(d.data.accountVisibility || "public"),
    accountStatus: String(d.data.accountStatus || "active"),
    role: normalizeRoleKey(d.data.role),
    verifiedBadge: Boolean(d.data.verifiedBadge),
    emailVerified: Boolean(d.data.emailVerified),
    followersCount: Number(d.data.followersCount || 0),
    followingCount: Number(d.data.followingCount || 0),
    postsCount: Number(d.data.postsCount || 0),
    createdAtMillis: d.timestamps.createdAt ?? null,
  }));

  if (body.roleFilter && body.roleFilter !== "all") {
    users = users.filter((u) => u.role === body.roleFilter);
  }
  if (q.length > 0) {
    users = users.filter(
      (u) =>
        u.username.toLowerCase().includes(q) ||
        u.fullName.toLowerCase().includes(q) ||
        u.uid.toLowerCase().includes(q)
    );
  }

  return jsonResponse({ users: users.slice(0, limitCount) });
}

async function lookupAuthUserEmail(
  targetUid: string
): Promise<{ email?: string; emailVerified?: boolean } | null> {
  try {
    const baseUrl = getSupabaseUrl();
    if (!baseUrl) return null;
    const resp = await fetch(
      `${baseUrl}/auth/v1/admin/users/${encodeURIComponent(targetUid)}`,
      {
        method: "GET",
        headers: getServiceRoleHeaders(),
      }
    );
    if (!resp.ok) return null;
    const data = (await resp.json().catch(() => ({}))) as {
      email?: string;
      email_confirmed_at?: string | null;
    };
    if (!data.email) return null;
    return {
      email: data.email,
      emailVerified: Boolean(data.email_confirmed_at),
    };
  } catch {
    return null;
  }
}

export async function handleAdminGetUserInspection(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "users.inspect");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{ targetUid?: string }>(req);
  const targetUid = String(body.targetUid || "").trim();
  if (!targetUid) {
    return jsonResponse({ error: "Missing targetUid" }, 400);
  }

  const [
    userDoc,
    roleDoc,
    restrictionDocs,
    noteDocs,
    reportsAgainstDocs,
    appealsDocs,
    walletDoc,
    authUser,
  ] = await Promise.all([
    getDoc(`users/${targetUid}`),
    getDoc(`adminRoles/${targetUid}`),
    runQuery({
      collectionId: "userRestrictions",
      filters: [{ field: "uid", op: "EQUAL", value: targetUid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 20,
    }),
    roleHasPermission(ctx.role, "users.notes")
      ? runQuery({
          collectionId: "adminUserNotes",
          filters: [{ field: "targetUid", op: "EQUAL", value: targetUid }],
          orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
          limit: 20,
        })
      : Promise.resolve([]),
    runQuery({
      collectionId: "moderationReports",
      filters: [{ field: "targetOwnerUid", op: "EQUAL", value: targetUid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 20,
    }),
    runQuery({
      collectionId: "appeals",
      filters: [{ field: "appellantUid", op: "EQUAL", value: targetUid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 10,
    }),
    roleHasPermission(ctx.role, "finance.view")
      ? getDoc(`walletAccounts/${targetUid}`)
      : Promise.resolve(null),
    lookupAuthUserEmail(targetUid),
  ]);

  if (!userDoc.exists) {
    return jsonResponse({ error: "User not found" }, 404);
  }

  const data = userDoc.data;
  const sanitizedEmail = authUser?.email
    ? authUser.email.replace(/^(.{2}).+(@.+)$/, "$1***$2")
    : null;

  return jsonResponse({
    profile: {
      uid: targetUid,
      username: data.username || "",
      fullName: data.fullName || "",
      bio: data.bio || "",
      photoURL: data.photoURL || null,
      accountVisibility: data.accountVisibility || "public",
      accountStatus: data.accountStatus || "active",
      role:
        roleDoc.exists && roleDoc.data.active !== false
          ? normalizeRoleKey(roleDoc.data.role)
          : normalizeRoleKey(data.role),
      verifiedBadge: Boolean(data.verifiedBadge),
      emailVerified: Boolean(authUser?.emailVerified ?? data.emailVerified),
      maskedEmail: sanitizedEmail,
      followersCount: Number(data.followersCount || 0),
      followingCount: Number(data.followingCount || 0),
      postsCount: Number(data.postsCount || 0),
      createdAtMillis: userDoc.timestamps.createdAt ?? null,
    },
    restrictions: restrictionDocs.map((d) => ({
      ...d.data,
      restrictionId: d.data.restrictionId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
      expiresAtMillis: d.timestamps.expiresAt ?? null,
    })),
    adminNotes: noteDocs.map((d) => ({
      ...d.data,
      noteId: d.data.noteId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    reportsAgainst: reportsAgainstDocs.map((d) => ({
      reportId: d.id,
      targetType: d.data.targetType,
      reason: d.data.reason,
      status: d.data.status,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    appeals: appealsDocs.map((d) => ({
      ...d.data,
      appealId: d.data.appealId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    walletSummary:
      walletDoc && walletDoc.exists
        ? {
            currency: walletDoc.data.currency || "KES",
            availableMinorUnits: Number(walletDoc.data.availableMinorUnits || 0),
            pendingMinorUnits: Number(walletDoc.data.pendingMinorUnits || 0),
            status: walletDoc.data.status || "disabled",
          }
        : null,
  });
}

export async function handleAdminManageUserAccount(req: Request): Promise<Response> {
  const body = await readJsonBody<{
    targetUid?: string;
    action?: "warn" | "restrict" | "suspend" | "reinstate" | "toggle_verified" | "add_note";
    reason?: string;
    restrictionScope?: "posting" | "messaging" | "tournaments" | "full_suspension";
    durationHours?: number;
    verifiedBadge?: boolean;
    note?: string;
  }>(req);

  const action = body.action;
  const requiredPerm =
    action === "warn"
      ? "users.warn"
      : action === "restrict"
        ? "users.restrict"
        : action === "suspend"
          ? "users.suspend"
          : action === "reinstate"
            ? "users.reinstate"
            : action === "toggle_verified"
              ? "users.verify"
              : action === "add_note"
                ? "users.notes"
                : "";

  if (!action || !requiredPerm) {
    return jsonResponse({ error: "Unsupported user management action." }, 400);
  }

  const auth = await requireStaffPermission(req, requiredPerm);
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const targetUid = String(body.targetUid || "").trim();
  const reason = String(body.reason || body.note || "").trim();
  if (!targetUid || reason.length < 4) {
    return jsonResponse(
      { error: "targetUid and a reason/note (>= 4 chars) are required." },
      400
    );
  }
  if (targetUid === ctx.uid && (action === "suspend" || action === "restrict")) {
    return jsonResponse(
      { error: "Administrators cannot suspend or restrict themselves." },
      400
    );
  }

  const [targetDoc, targetRoleDoc] = await Promise.all([
    getDoc(`users/${targetUid}`),
    getDoc(`adminRoles/${targetUid}`),
  ]);
  if (!targetDoc.exists) {
    return jsonResponse({ error: "User not found." }, 404);
  }

  const targetRole =
    targetRoleDoc.exists && targetRoleDoc.data.active !== false
      ? normalizeRoleKey(targetRoleDoc.data.role)
      : normalizeRoleKey(targetDoc.data.role);

  if (
    (targetRole === "super_admin" || targetRole === "admin") &&
    ctx.role !== "super_admin" &&
    action !== "add_note"
  ) {
    return jsonResponse(
      { error: "Only a Super Admin can modify standing of Administrator accounts." },
      403
    );
  }

  const prevStatus = String(targetDoc.data.accountStatus || "active");
  const prevVerified = Boolean(targetDoc.data.verifiedBadge);

  if (action === "add_note") {
    const noteId = newAutoId();
    await setDoc(`adminUserNotes/${noteId}`, {
      noteId,
      targetUid,
      authorUid: ctx.uid,
      authorName: ctx.displayName,
      authorRole: ctx.role,
      note: (body.note || reason).slice(0, 1000),
      createdAt: serverTimestamp(),
    });
    const auditId = await writeAdminAuditLog({
      actorUid: ctx.uid,
      actorName: ctx.displayName,
      actorRole: ctx.role,
      actionType: "USER_ADMIN_NOTE_ADDED",
      category: "user_management",
      targetCollection: "adminUserNotes",
      targetId: noteId,
      targetUid,
      reason: "Internal administrative note recorded",
    });
    return jsonResponse({ ok: true, noteId, auditLogId: auditId });
  }

  if (action === "toggle_verified") {
    const nextVerified =
      body.verifiedBadge !== undefined ? Boolean(body.verifiedBadge) : !prevVerified;
    await commitWrites([
      {
        docPath: `users/${targetUid}`,
        data: { verifiedBadge: nextVerified, updatedAt: serverTimestamp() },
        merge: true,
        precondition: { exists: true },
      },
    ]);
    const auditId = await writeAdminAuditLog({
      actorUid: ctx.uid,
      actorName: ctx.displayName,
      actorRole: ctx.role,
      actionType: nextVerified ? "USER_VERIFIED_GRANTED" : "USER_VERIFIED_REVOKED",
      category: "user_management",
      targetCollection: "users",
      targetId: targetUid,
      targetUid,
      reason,
      beforeSummary: { verifiedBadge: prevVerified },
      afterSummary: { verifiedBadge: nextVerified },
    });
    await dispatchUserNotification({
      recipientUid: targetUid,
      eventId: `verify_${auditId}`,
      category: "admin_alert",
      title: nextVerified ? "Account Verified" : "Verification Status Updated",
      body: nextVerified
        ? "Your VideoGram verification badge has been activated."
        : "Your verification badge was removed following an account review.",
      actorUid: ctx.uid,
      actorName: ctx.displayName,
      referenceId: auditId,
    }).catch(() => undefined);
    return jsonResponse({ ok: true, verifiedBadge: nextVerified, auditLogId: auditId });
  }

  const durationHours = Number(body.durationHours || 0);
  const expiresAt =
    durationHours > 0
      ? timestampMillis(Date.now() + durationHours * 60 * 60 * 1000)
      : null;
  const restrictionId = newAutoId();

  if (action === "suspend") {
    await commitWrites([
      {
        docPath: `users/${targetUid}`,
        data: { accountStatus: "suspended", updatedAt: serverTimestamp() },
        merge: true,
        precondition: { exists: true },
      },
      {
        docPath: `userRestrictions/${restrictionId}`,
        data: {
          restrictionId,
          uid: targetUid,
          restrictionType: "suspend",
          scope: body.restrictionScope || "full_suspension",
          reason: reason.slice(0, 500),
          active: true,
          expiresAt,
          issuedByUid: ctx.uid,
          issuedByName: ctx.displayName,
          issuedByRole: ctx.role,
          createdAt: serverTimestamp(),
        },
        precondition: { exists: false },
      },
    ]);
  } else if (action === "reinstate") {
    const activeRestrictions = await runQuery({
      collectionId: "userRestrictions",
      filters: [
        { field: "uid", op: "EQUAL", value: targetUid },
        { field: "active", op: "EQUAL", value: true },
      ],
      limit: 50,
    });
    await commitWrites([
      {
        docPath: `users/${targetUid}`,
        data: { accountStatus: "active", updatedAt: serverTimestamp() },
        merge: true,
        precondition: { exists: true },
      },
      ...activeRestrictions.map((rDoc) => ({
        docPath: rDoc.path,
        data: {
          active: false,
          liftedByUid: ctx.uid,
          liftedReason: reason.slice(0, 300),
          liftedAt: serverTimestamp(),
        },
        merge: true,
      })),
    ]);
  } else {
    await setDoc(`userRestrictions/${restrictionId}`, {
      restrictionId,
      uid: targetUid,
      restrictionType: action,
      scope: body.restrictionScope || (action === "warn" ? "warning" : "posting"),
      reason: reason.slice(0, 500),
      active: action === "restrict",
      expiresAt,
      issuedByUid: ctx.uid,
      issuedByName: ctx.displayName,
      issuedByRole: ctx.role,
      createdAt: serverTimestamp(),
    });
  }

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: `USER_${action.toUpperCase()}`,
    category: "user_management",
    targetCollection: "users",
    targetId: targetUid,
    targetUid,
    reason,
    beforeSummary: { accountStatus: prevStatus },
    afterSummary: {
      accountStatus:
        action === "suspend"
          ? "suspended"
          : action === "reinstate"
            ? "active"
            : prevStatus,
      restrictionScope: body.restrictionScope || null,
      durationHours: durationHours || null,
    },
  });

  await dispatchUserNotification({
    recipientUid: targetUid,
    eventId: `account_${action}_${auditId}`,
    category: "account_restriction",
    title:
      action === "suspend"
        ? "Account Suspended"
        : action === "reinstate"
          ? "Account Reinstated"
          : action === "restrict"
            ? "Account Feature Restricted"
            : "Community Guidelines Warning",
    body: reason.slice(0, 220),
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    referenceId: auditId,
  }).catch(() => undefined);

  return jsonResponse({ ok: true, action, auditLogId: auditId });
}

// =========================================================================
// MODERATION QUEUE, ACTIONS & APPEALS
// =========================================================================

function derivePriority(reason: string, targetType: string): "high" | "medium" | "low" {
  const n = reason.toLowerCase();
  if (
    n.includes("self_harm") ||
    n.includes("violence") ||
    n.includes("exploitation") ||
    n.includes("fraud") ||
    n.includes("hate")
  ) {
    return "high";
  }
  if (targetType === "user" || n.includes("harassment") || n.includes("impersonation")) {
    return "medium";
  }
  return "low";
}

export async function handleAdminListModerationQueue(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "moderation.view");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    statusFilter?: string;
    targetTypeFilter?: string;
    assignedOnly?: boolean;
  }>(req);

  const [reportsDocs, rawReportsDocs, appealsDocs, actionsDocs] = await Promise.all([
    runQuery({
      collectionId: "moderationReports",
      filters:
        body.statusFilter && body.statusFilter !== "all"
          ? [{ field: "status", op: "EQUAL", value: body.statusFilter }]
          : undefined,
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 80,
    }),
    runQuery({
      collectionId: "reports",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 40,
    }),
    runQuery({
      collectionId: "appeals",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 40,
    }),
    runQuery({
      collectionId: "moderationActions",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 50,
    }),
  ]);

  const seenIds = new Set<string>();
  const reports: Array<Record<string, unknown>> = [];
  for (const d of reportsDocs) {
    seenIds.add(d.id);
    const item = d.data;
    if (
      body.targetTypeFilter &&
      body.targetTypeFilter !== "all" &&
      item.targetType !== body.targetTypeFilter
    ) {
      continue;
    }
    if (body.assignedOnly && item.assignedModeratorUid !== ctx.uid) {
      continue;
    }
    reports.push({
      ...item,
      reportId: item.reportId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
      updatedAtMillis: d.timestamps.updatedAt ?? null,
    });
  }

  if (
    !body.statusFilter ||
    body.statusFilter === "all" ||
    body.statusFilter === "pending_review"
  ) {
    for (const d of rawReportsDocs) {
      if (seenIds.has(d.id)) continue;
      const item = d.data;
      if (
        body.targetTypeFilter &&
        body.targetTypeFilter !== "all" &&
        item.targetType !== body.targetTypeFilter
      ) {
        continue;
      }
      if (body.assignedOnly) continue;
      reports.push({
        reportId: d.id,
        sourceReportId: d.id,
        reporterUid: item.reporterUid || "",
        targetType: item.targetType || "post",
        targetId: item.targetId || "",
        targetOwnerUid: item.targetOwnerUid || "",
        postId: item.postId ?? null,
        reason: item.reason || "other",
        details: item.details || "",
        priority: derivePriority(String(item.reason || ""), String(item.targetType || "")),
        status: item.status || "pending_review",
        aiAdvisory: {
          advisoryOnly: true,
          status: "manual_review_only",
          riskScore: null,
          suggestedAction: null,
          rationale: null,
        },
        createdAtMillis: d.timestamps.createdAt ?? null,
      });
    }
  }

  return jsonResponse({
    reports,
    appeals: appealsDocs.map((d) => ({
      ...d.data,
      appealId: d.data.appealId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
      resolvedAtMillis: d.timestamps.resolvedAt ?? null,
    })),
    actions: actionsDocs.map((d) => ({
      ...d.data,
      actionId: d.data.actionId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
  });
}

export async function handleAdminAssignModerationReport(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "moderation.assign");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{ reportId?: string }>(req);
  const reportId = String(body.reportId || "").trim();
  if (!reportId) {
    return jsonResponse({ error: "Missing reportId" }, 400);
  }

  const modDoc = await getDoc(`moderationReports/${reportId}`);
  let targetOwnerUid: string | null = (modDoc.data.targetOwnerUid as string) || null;

  if (!modDoc.exists) {
    const rawDoc = await getDoc(`reports/${reportId}`);
    if (!rawDoc.exists) {
      return jsonResponse({ error: "Report not found." }, 404);
    }
    const raw = rawDoc.data;
    targetOwnerUid = (raw.targetOwnerUid as string) || null;
    await setDoc(`moderationReports/${reportId}`, {
      reportId,
      sourceReportId: reportId,
      reporterUid: raw.reporterUid || "",
      targetType: raw.targetType || "post",
      targetId: raw.targetId || "",
      targetOwnerUid: raw.targetOwnerUid || "",
      postId: raw.postId ?? null,
      reason: raw.reason || "other",
      details: raw.details || "",
      priority: derivePriority(String(raw.reason || ""), String(raw.targetType || "")),
      status: "under_review",
      assignedModeratorUid: ctx.uid,
      assignedModeratorName: ctx.displayName,
      aiAdvisory: { advisoryOnly: true, status: "manual_review_only" },
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    });
  } else {
    await commitWrites([
      {
        docPath: `moderationReports/${reportId}`,
        data: {
          status: "under_review",
          assignedModeratorUid: ctx.uid,
          assignedModeratorName: ctx.displayName,
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: { exists: true },
      },
    ]);
  }

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: "MODERATION_REPORT_ASSIGNED",
    category: "moderation",
    targetCollection: "moderationReports",
    targetId: reportId,
    targetUid: targetOwnerUid,
    reason: `Assigned to ${ctx.displayName}`,
  });

  return jsonResponse({ ok: true, reportId, assignedToUid: ctx.uid, auditLogId: auditId });
}

export async function handleAdminTakeModerationAction(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "moderation.act");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    reportId?: string;
    action?:
      | "dismiss"
      | "restrict_visibility"
      | "remove_content"
      | "warn_user"
      | "suspend_user"
      | "reinstate_user";
    reason?: string;
    durationHours?: number;
  }>(req);

  const reportId = String(body.reportId || "").trim();
  const action = body.action;
  const reason = String(body.reason || "").trim();
  if (!reportId || !action || reason.length < 4) {
    return jsonResponse(
      { error: "reportId, action, and a resolution reason (>= 4 chars) are required." },
      400
    );
  }

  let modDoc = await getDoc(`moderationReports/${reportId}`);
  if (!modDoc.exists) {
    const rawDoc = await getDoc(`reports/${reportId}`);
    if (!rawDoc.exists) {
      return jsonResponse({ error: "Moderation report not found." }, 404);
    }
    const raw = rawDoc.data;
    await setDoc(`moderationReports/${reportId}`, {
      reportId,
      sourceReportId: reportId,
      reporterUid: raw.reporterUid || "",
      targetType: raw.targetType || "post",
      targetId: raw.targetId || "",
      targetOwnerUid: raw.targetOwnerUid || "",
      postId: raw.postId ?? null,
      reason: raw.reason || "other",
      details: raw.details || "",
      priority: derivePriority(String(raw.reason || ""), String(raw.targetType || "")),
      status: "under_review",
      aiAdvisory: { advisoryOnly: true, status: "manual_review_only" },
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    });
    modDoc = await getDoc(`moderationReports/${reportId}`);
  }

  const report = modDoc.data;
  const targetType = String(report.targetType || "post");
  const targetId = String(report.targetId || "");
  const targetOwnerUid = String(report.targetOwnerUid || "");
  const postId = typeof report.postId === "string" ? report.postId : undefined;

  if (targetOwnerUid === ctx.uid && action !== "dismiss") {
    return jsonResponse(
      { error: "Moderators cannot adjudicate enforcement on their own content." },
      403
    );
  }

  const actionId = newAutoId();
  const nextReportStatus = action === "dismiss" ? "dismissed" : "action_taken";
  const writes: Parameters<typeof commitWrites>[0] = [];

  if (action === "remove_content" || action === "restrict_visibility") {
    const newContentStatus = action === "remove_content" ? "deleted" : "hidden";
    if (targetType === "post" && targetId) {
      writes.push({
        docPath: `posts/${targetId}`,
        data: { status: newContentStatus, updatedAt: serverTimestamp() },
        merge: true,
      });
    } else if (targetType === "reel" && targetId) {
      writes.push({
        docPath: `reels/${targetId}`,
        data: { status: newContentStatus, updatedAt: serverTimestamp() },
        merge: true,
      });
    } else if (targetType === "story" && targetId) {
      writes.push({
        docPath: `stories/${targetId}`,
        data: { status: newContentStatus, updatedAt: serverTimestamp() },
        merge: true,
      });
    } else if (targetType === "note" && targetId) {
      writes.push({
        docPath: `notes/${targetId}`,
        data: { status: newContentStatus, updatedAt: serverTimestamp() },
        merge: true,
      });
    } else if (targetType === "comment" && targetId && postId) {
      writes.push({
        docPath: `posts/${postId}/comments/${targetId}`,
        data: { status: "deleted", updatedAt: serverTimestamp() },
        merge: true,
      });
    }
  } else if (action === "suspend_user" && targetOwnerUid) {
    const durationHours = Number(body.durationHours || 72);
    const expiresAt =
      durationHours > 0
        ? timestampMillis(Date.now() + durationHours * 60 * 60 * 1000)
        : null;
    const restrictionId = newAutoId();
    writes.push(
      {
        docPath: `users/${targetOwnerUid}`,
        data: { accountStatus: "suspended", updatedAt: serverTimestamp() },
        merge: true,
      },
      {
        docPath: `userRestrictions/${restrictionId}`,
        data: {
          restrictionId,
          uid: targetOwnerUid,
          restrictionType: "suspend",
          scope: "full_suspension",
          reason: reason.slice(0, 500),
          active: true,
          expiresAt,
          reportId,
          issuedByUid: ctx.uid,
          issuedByName: ctx.displayName,
          issuedByRole: ctx.role,
          createdAt: serverTimestamp(),
        },
        precondition: { exists: false },
      }
    );
  } else if (action === "reinstate_user" && targetOwnerUid) {
    writes.push({
      docPath: `users/${targetOwnerUid}`,
      data: { accountStatus: "active", updatedAt: serverTimestamp() },
      merge: true,
    });
  } else if (action === "warn_user" && targetOwnerUid) {
    const restrictionId = newAutoId();
    writes.push({
      docPath: `userRestrictions/${restrictionId}`,
      data: {
        restrictionId,
        uid: targetOwnerUid,
        restrictionType: "warn",
        scope: "warning",
        reason: reason.slice(0, 500),
        active: false,
        reportId,
        issuedByUid: ctx.uid,
        issuedByName: ctx.displayName,
        issuedByRole: ctx.role,
        createdAt: serverTimestamp(),
      },
      precondition: { exists: false },
    });
  }

  writes.push(
    {
      docPath: `moderationActions/${actionId}`,
      data: {
        actionId,
        reportId,
        targetType,
        targetId,
        targetOwnerUid,
        actionType: action,
        reason: reason.slice(0, 500),
        actorUid: ctx.uid,
        actorName: ctx.displayName,
        actorRole: ctx.role,
        createdAt: serverTimestamp(),
      },
      precondition: { exists: false },
    },
    {
      docPath: `moderationReports/${reportId}`,
      data: {
        status: nextReportStatus,
        assignedModeratorUid: report.assignedModeratorUid || ctx.uid,
        assignedModeratorName: report.assignedModeratorName || ctx.displayName,
        lastActionId: actionId,
        lastActionType: action,
        lastActionByUid: ctx.uid,
        resolutionNote: reason.slice(0, 500),
        resolvedAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      },
      merge: true,
    }
  );

  await commitWrites(writes);

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: `MODERATION_${action.toUpperCase()}`,
    category: "moderation",
    targetCollection: "moderationReports",
    targetId: reportId,
    targetUid: targetOwnerUid || null,
    reason,
    beforeSummary: { status: report.status || "pending_review" },
    afterSummary: { status: nextReportStatus, actionId },
  });

  if (targetOwnerUid && action !== "dismiss") {
    await dispatchUserNotification({
      recipientUid: targetOwnerUid,
      eventId: `mod_${actionId}`,
      category: action === "suspend_user" ? "account_restriction" : "moderation",
      title:
        action === "suspend_user"
          ? "Account Suspended"
          : action === "reinstate_user"
            ? "Account Reinstated"
            : "Content Moderation Notice",
      body: `Action: ${action.replace(/_/g, " ")}. Reason: ${reason.slice(0, 180)}`,
      actorUid: ctx.uid,
      actorName: ctx.displayName,
      referenceId: actionId,
    }).catch(() => undefined);
  }

  return jsonResponse({
    ok: true,
    reportId,
    actionId,
    status: nextReportStatus,
    auditLogId: auditId,
  });
}

export async function handleSubmitModerationAppeal(req: Request): Promise<Response> {
  const auth = await verifyAuthenticatedContext(req);
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    reportId?: string;
    actionId?: string;
    statement?: string;
  }>(req);
  const reportId = String(body.reportId || "").trim();
  const actionId = String(body.actionId || "").trim();
  const statement = String(body.statement || "").trim();

  if (!reportId || statement.length < 10) {
    return jsonResponse(
      { error: "reportId and an appeal statement (>= 10 characters) are required." },
      400
    );
  }

  const modDoc = await getDoc(`moderationReports/${reportId}`);
  if (!modDoc.exists) {
    return jsonResponse({ error: "Moderation case not found." }, 404);
  }
  const modData = modDoc.data;
  if (modData.targetOwnerUid !== ctx.uid) {
    return jsonResponse(
      { error: "Only the affected account owner can submit an appeal." },
      403
    );
  }

  const existing = await runQuery({
    collectionId: "appeals",
    filters: [
      { field: "reportId", op: "EQUAL", value: reportId },
      { field: "appellantUid", op: "EQUAL", value: ctx.uid },
    ],
    limit: 1,
  });
  if (existing.length > 0) {
    return jsonResponse(
      { error: "An appeal has already been submitted for this action." },
      409
    );
  }

  const appealId = newAutoId();
  await commitWrites([
    {
      docPath: `appeals/${appealId}`,
      data: {
        appealId,
        reportId,
        actionId: actionId || modData.lastActionId || null,
        appellantUid: ctx.uid,
        appellantName: ctx.displayName,
        originalActorUid: modData.lastActionByUid || null,
        targetType: modData.targetType || "post",
        targetId: modData.targetId || "",
        statement: statement.slice(0, 1000),
        status: "submitted",
        reviewedByUid: null,
        reviewedByName: null,
        decisionNote: null,
        createdAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      },
      precondition: { exists: false },
    },
    {
      docPath: `moderationReports/${reportId}`,
      data: { status: "appealed", updatedAt: serverTimestamp() },
      merge: true,
    },
  ]);

  return jsonResponse({ ok: true, appealId, status: "submitted" });
}

export async function handleAdminResolveModerationAppeal(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "moderation.resolve_appeal");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    appealId?: string;
    decision?: "upheld" | "overturned";
    reason?: string;
  }>(req);
  const appealId = String(body.appealId || "").trim();
  const decision = body.decision;
  const reason = String(body.reason || "").trim();

  if (!appealId || (decision !== "upheld" && decision !== "overturned") || reason.length < 5) {
    return jsonResponse(
      { error: "appealId, decision ('upheld' | 'overturned'), and reason (>= 5 chars) are required." },
      400
    );
  }

  const appealDoc = await getDoc(`appeals/${appealId}`);
  if (!appealDoc.exists) {
    return jsonResponse({ error: "Appeal not found." }, 404);
  }
  const appeal = appealDoc.data;
  if (appeal.status === "upheld" || appeal.status === "overturned") {
    return jsonResponse({ error: "Appeal has already been decided." }, 409);
  }
  if (appeal.originalActorUid === ctx.uid && ctx.role !== "super_admin") {
    return jsonResponse(
      {
        error:
          "Separation of duties: you cannot adjudicate an appeal for your own moderation action.",
      },
      403
    );
  }

  const writes: Parameters<typeof commitWrites>[0] = [
    {
      docPath: `appeals/${appealId}`,
      data: {
        status: decision,
        reviewedByUid: ctx.uid,
        reviewedByName: ctx.displayName,
        decisionNote: reason.slice(0, 500),
        resolvedAt: serverTimestamp(),
        updatedAt: serverTimestamp(),
      },
      merge: true,
    },
  ];

  if (decision === "overturned") {
    const targetType = String(appeal.targetType || "");
    const targetId = String(appeal.targetId || "");
    const appellantUid = String(appeal.appellantUid || "");
    if (targetType === "post" && targetId) {
      writes.push({
        docPath: `posts/${targetId}`,
        data: { status: "active", updatedAt: serverTimestamp() },
        merge: true,
      });
    } else if (targetType === "reel" && targetId) {
      writes.push({
        docPath: `reels/${targetId}`,
        data: { status: "active", updatedAt: serverTimestamp() },
        merge: true,
      });
    } else if (targetType === "user" && appellantUid) {
      writes.push({
        docPath: `users/${appellantUid}`,
        data: { accountStatus: "active", updatedAt: serverTimestamp() },
        merge: true,
      });
    }
    if (appeal.reportId) {
      writes.push({
        docPath: `moderationReports/${String(appeal.reportId)}`,
        data: { status: "dismissed", updatedAt: serverTimestamp() },
        merge: true,
      });
    }
  } else if (appeal.reportId) {
    writes.push({
      docPath: `moderationReports/${String(appeal.reportId)}`,
      data: { status: "action_taken", updatedAt: serverTimestamp() },
      merge: true,
    });
  }

  await commitWrites(writes);

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: `APPEAL_${decision.toUpperCase()}`,
    category: "moderation",
    targetCollection: "appeals",
    targetId: appealId,
    targetUid: (appeal.appellantUid as string) || null,
    reason,
    beforeSummary: { status: appeal.status },
    afterSummary: { status: decision },
  });

  if (appeal.appellantUid) {
    await dispatchUserNotification({
      recipientUid: String(appeal.appellantUid),
      eventId: `appeal_${appealId}_${decision}`,
      category: "moderation",
      title: decision === "overturned" ? "Appeal Approved" : "Appeal Upheld",
      body: reason.slice(0, 200),
      actorUid: ctx.uid,
      actorName: ctx.displayName,
      referenceId: appealId,
    }).catch(() => undefined);
  }

  return jsonResponse({ ok: true, appealId, status: decision, auditLogId: auditId });
}

// =========================================================================
// TOURNAMENT OVERSIGHT
// =========================================================================

export async function handleAdminTournamentOversightOverview(
  req: Request
): Promise<Response> {
  const auth = await requireStaffPermission(req, "tournaments.view");
  if (auth.error) return auth.error;

  const [tournamentsDocs, disputesDocs, announcementsDocs] = await Promise.all([
    runQuery({
      collectionId: "tournaments",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 60,
    }),
    runQuery({
      collectionId: "matchDisputes",
      filters: [{ field: "status", op: "IN", value: ["open", "under_review", "appealed"] }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 40,
    }),
    runQuery({
      collectionId: "tournamentAnnouncements",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 30,
    }),
  ]);

  return jsonResponse({
    tournaments: tournamentsDocs.map((d) => ({
      ...d.data,
      tournamentId: d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    openDisputes: disputesDocs.map((d) => ({
      ...d.data,
      disputeId: d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    announcements: announcementsDocs.map((d) => ({
      ...d.data,
      announcementId: d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
  });
}

export async function handleAdminTournamentOversightAction(
  req: Request
): Promise<Response> {
  const body = await readJsonBody<{
    tournamentId?: string;
    action?: "complete" | "cancel" | "open_registration" | "start" | "post_announcement";
    title?: string;
    message?: string;
    reason?: string;
  }>(req);

  const action = body.action;
  const requiredPerm =
    action === "post_announcement" ? "tournaments.announce" : "tournaments.manage";
  const auth = await requireStaffPermission(req, requiredPerm);
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const tournamentId = String(body.tournamentId || "").trim();
  if (!tournamentId || !action) {
    return jsonResponse({ error: "tournamentId and action are required." }, 400);
  }

  const tDoc = await getDoc(`tournaments/${tournamentId}`);
  if (!tDoc.exists) {
    return jsonResponse({ error: "Tournament not found." }, 404);
  }
  const tData = tDoc.data;
  const tournamentTitle = String(tData.title || "Tournament");

  if (action === "post_announcement") {
    const annTitle = String(body.title || `${tournamentTitle} Update`).trim().slice(0, 100);
    const annMsg = String(body.message || body.reason || "").trim();
    if (annMsg.length < 4) {
      return jsonResponse({ error: "Announcement message (>= 4 chars) is required." }, 400);
    }

    const annId = newAutoId();
    await commitWrites([
      {
        docPath: `tournamentAnnouncements/${annId}`,
        data: {
          announcementId: annId,
          tournamentId,
          tournamentTitle,
          title: annTitle,
          message: annMsg.slice(0, 600),
          authorUid: ctx.uid,
          authorName: ctx.displayName,
          authorRole: ctx.role,
          createdAt: serverTimestamp(),
        },
        precondition: { exists: false },
      },
    ]);

    const auditId = await writeAdminAuditLog({
      actorUid: ctx.uid,
      actorName: ctx.displayName,
      actorRole: ctx.role,
      actionType: "TOURNAMENT_ANNOUNCEMENT_POSTED",
      category: "tournament",
      targetCollection: "tournamentAnnouncements",
      targetId: annId,
      reason: annTitle,
      afterSummary: { tournamentId, announcementId: annId },
    });

    return jsonResponse({ ok: true, announcementId: annId, auditLogId: auditId });
  }

  const reason = String(
    body.reason || `Status changed via Tournament Oversight (${action})`
  ).trim();
  const nextStatus =
    action === "complete"
      ? "completed"
      : action === "cancel"
        ? "cancelled"
        : action === "open_registration"
          ? "registration_open"
          : "ongoing";

  await commitWrites([
    {
      docPath: `tournaments/${tournamentId}`,
      data: { status: nextStatus, updatedAt: serverTimestamp() },
      merge: true,
    },
  ]);

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: `TOURNAMENT_${action.toUpperCase()}`,
    category: "tournament",
    targetCollection: "tournaments",
    targetId: tournamentId,
    targetUid: (tData.organizerUid as string) || null,
    reason,
    beforeSummary: { status: tData.status },
    afterSummary: { status: nextStatus },
  });

  return jsonResponse({ ok: true, tournamentId, status: nextStatus, auditLogId: auditId });
}
