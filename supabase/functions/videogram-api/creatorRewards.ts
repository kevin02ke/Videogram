import {
  commitWrites,
  countQuery,
  dispatchUserNotification,
  getDoc,
  newAutoId,
  runQuery,
  serverTimestamp,
  setDoc,
  SupabaseConflictError,
  type SupabaseDoc,
} from "./supabaseRest.ts";
import {
  jsonResponse,
  readJsonBody,
  requireStaffPermission,
  verifyAuthenticatedContext,
  writeAdminAuditLog,
} from "./rbac.ts";

const CONFIG_DOC_PATH = "monetizationConfig/global";

export interface GiftCatalogItemConfig {
  giftId: string;
  name: string;
  priceMinorUnits: number;
  feeMinorUnits: number;
  accentHex: string;
  active: boolean;
}

export interface MonetizationConfigData {
  minFollowers: number;
  minValidViews30d: number;
  minAccountAgeDays: number;
  minOriginalVideos30d: number;
  minWatchMs: number;
  dedupeWindowHours: number;
  giftCreatorSharePct: number;
  giftPlatformSharePct: number;
  adCreatorPoolPct: number;
  adPlatformSharePct: number;
  minWithdrawalMinorUnits: number;
  withdrawalFeeFlatMinorUnits: number;
  monthlyMaxRewardsBudgetMinorUnits: number;
  referralPointsPerVerifiedInvite: number;
  referralMonthlyPointsCap: number;
  giftCatalog: GiftCatalogItemConfig[];
  updatedAt?: string | null;
}

export const DEFAULT_GIFT_CATALOG: GiftCatalogItemConfig[] = [
  { giftId: "rose", name: "Rose", priceMinorUnits: 1000, feeMinorUnits: 0, accentHex: "#E91E63", active: true },
  { giftId: "star", name: "Star", priceMinorUnits: 5000, feeMinorUnits: 0, accentHex: "#F59E0B", active: true },
  { giftId: "diamond", name: "Diamond", priceMinorUnits: 10000, feeMinorUnits: 0, accentHex: "#0EA5E9", active: true },
  { giftId: "crown", name: "Crown", priceMinorUnits: 50000, feeMinorUnits: 0, accentHex: "#8B5CF6", active: true },
  { giftId: "golden_lion", name: "Golden Lion", priceMinorUnits: 100000, feeMinorUnits: 0, accentHex: "#D97706", active: true },
];

export const DEFAULT_MONETIZATION_CONFIG: MonetizationConfigData = {
  minFollowers: 500,
  minValidViews30d: 5000,
  minAccountAgeDays: 30,
  minOriginalVideos30d: 5,
  minWatchMs: 3000,
  dedupeWindowHours: 24,
  giftCreatorSharePct: 80,
  giftPlatformSharePct: 20,
  adCreatorPoolPct: 40,
  adPlatformSharePct: 60,
  minWithdrawalMinorUnits: 20000, // KSh 200
  withdrawalFeeFlatMinorUnits: 0,
  monthlyMaxRewardsBudgetMinorUnits: 4760000, // KSh 47,600 (4 weekly + 1 monthly)
  referralPointsPerVerifiedInvite: 10,
  referralMonthlyPointsCap: 200,
  giftCatalog: DEFAULT_GIFT_CATALOG,
};

function parseGiftCatalog(raw: unknown): GiftCatalogItemConfig[] {
  if (!Array.isArray(raw) || raw.length === 0) return DEFAULT_GIFT_CATALOG;
  const parsed: GiftCatalogItemConfig[] = [];
  for (const item of raw) {
    if (!item || typeof item !== "object") continue;
    const obj = item as Record<string, unknown>;
    const giftId = String(obj.giftId || "").trim();
    const name = String(obj.name || "").trim();
    const price = Math.max(100, Math.round(Number(obj.priceMinorUnits || 0)));
    const fee = Math.max(0, Math.round(Number(obj.feeMinorUnits || 0)));
    if (giftId && name) {
      parsed.push({
        giftId,
        name,
        priceMinorUnits: price,
        feeMinorUnits: fee,
        accentHex: String(obj.accentHex || "#E91E63"),
        active: obj.active !== false,
      });
    }
  }
  return parsed.length > 0 ? parsed : DEFAULT_GIFT_CATALOG;
}

export async function ensureGlobalMonetizationConfig(): Promise<MonetizationConfigData> {
  const existing = await getDoc(CONFIG_DOC_PATH).catch(() => null);
  if (existing && existing.exists) {
    const d = existing.data;
    const giftCreator = Math.min(95, Math.max(10, Math.round(Number(d.giftCreatorSharePct ?? 80))));
    const adCreator = Math.min(90, Math.max(5, Math.round(Number(d.adCreatorPoolPct ?? 40))));
    return {
      minFollowers: Math.max(1, Math.round(Number(d.minFollowers ?? 500))),
      minValidViews30d: Math.max(1, Math.round(Number(d.minValidViews30d ?? 5000))),
      minAccountAgeDays: Math.max(1, Math.round(Number(d.minAccountAgeDays ?? 30))),
      minOriginalVideos30d: Math.max(1, Math.round(Number(d.minOriginalVideos30d ?? 5))),
      minWatchMs: Math.max(1000, Math.round(Number(d.minWatchMs ?? 3000))),
      dedupeWindowHours: Math.max(1, Math.round(Number(d.dedupeWindowHours ?? 24))),
      giftCreatorSharePct: giftCreator,
      giftPlatformSharePct: 100 - giftCreator,
      adCreatorPoolPct: adCreator,
      adPlatformSharePct: 100 - adCreator,
      minWithdrawalMinorUnits: Math.max(1000, Math.round(Number(d.minWithdrawalMinorUnits ?? 20000))),
      withdrawalFeeFlatMinorUnits: Math.max(0, Math.round(Number(d.withdrawalFeeFlatMinorUnits ?? 0))),
      monthlyMaxRewardsBudgetMinorUnits: Math.max(100000, Math.round(Number(d.monthlyMaxRewardsBudgetMinorUnits ?? 4760000))),
      referralPointsPerVerifiedInvite: Math.max(1, Math.round(Number(d.referralPointsPerVerifiedInvite ?? 10))),
      referralMonthlyPointsCap: Math.max(10, Math.round(Number(d.referralMonthlyPointsCap ?? 200))),
      giftCatalog: parseGiftCatalog(d.giftCatalog),
      updatedAt: existing.timestamps.updatedAt ? new Date(existing.timestamps.updatedAt).toISOString() : null,
    };
  }

  await setDoc(CONFIG_DOC_PATH, {
    ...DEFAULT_MONETIZATION_CONFIG,
    updatedAt: serverTimestamp(),
  });
  return DEFAULT_MONETIZATION_CONFIG;
}

function normalizeKenyaMsisdn(raw: string): string | null {
  const digits = raw.replace(/\D/g, "");
  if (/^254(7|1)\d{8}$/.test(digits)) return digits;
  if (/^0(7|1)\d{8}$/.test(digits)) return `254${digits.slice(1)}`;
  if (/^(7|1)\d{8}$/.test(digits)) return `254${digits}`;
  return null;
}

function maskMsisdn(msisdn: string): string {
  if (msisdn.length < 7) return "***";
  return `${msisdn.slice(0, 5)}****${msisdn.slice(-3)}`;
}

function computeCreatorLevel(params: {
  followers: number;
  validViews30d: number;
  totalPosts: number;
  profileComplete: boolean;
}): string {
  const { followers, validViews30d, totalPosts, profileComplete } = params;
  if (followers >= 50000 && validViews30d >= 500000) return "legend";
  if (followers >= 10000 && validViews30d >= 100000) return "diamond";
  if (followers >= 2000 && validViews30d >= 25000) return "gold";
  if (followers >= 500 && validViews30d >= 5000) return "silver";
  if (followers >= 100 && totalPosts >= 3) return "rising";
  if (profileComplete && totalPosts >= 1) return "beginner";
  return "beginner";
}

function monthKeyNow(): string {
  const now = new Date();
  const y = now.getUTCFullYear();
  const m = String(now.getUTCMonth() + 1).padStart(2, "0");
  return `${y}-${m}`;
}

function dayBucketForWindow(hours: number): string {
  const windowMs = Math.max(1, hours) * 3600 * 1000;
  return String(Math.floor(Date.now() / windowMs));
}

function roundScore(val: number): number {
  return Math.round(val * 100) / 100;
}

function computeWeightedScore(entry: {
  judgesScore: number;
  engagementScore: number;
  consistencyScore: number;
  audienceVoteScore: number;
}): number {
  const clampedJudges = Math.min(100, Math.max(0, entry.judgesScore));
  const clampedEng = Math.min(100, Math.max(0, entry.engagementScore));
  const clampedCons = Math.min(100, Math.max(0, entry.consistencyScore));
  const clampedVote = Math.min(100, Math.max(0, entry.audienceVoteScore));
  return roundScore(
    clampedJudges * 0.4 +
      clampedEng * 0.3 +
      clampedCons * 0.2 +
      clampedVote * 0.1
  );
}

async function computeCreatorDashboardState(
  uid: string,
  config: MonetizationConfigData
): Promise<{
  profile: Record<string, unknown>;
  userSummary: {
    uid: string;
    username: string;
    fullName: string;
    followersCount: number;
    postsCount: number;
    accountStatus: string;
    accountAgeDays: number;
    emailVerified: boolean;
  };
  wallet: {
    availableMinorUnits: number;
    pendingMinorUnits: number;
    heldWithdrawalMinorUnits: number;
    totalDepositedMinorUnits: number;
    totalWithdrawnMinorUnits: number;
  };
}> {
  const thirtyDaysAgo = new Date(Date.now() - 30 * 24 * 3600 * 1000);
  const [userDoc, monDoc, walletDoc, viewDocs, videoPostsDocs, reelsDocs, referralDocs] =
    await Promise.all([
      getDoc(`users/${uid}`),
      getDoc(`creatorMonetizationProfiles/${uid}`),
      getDoc(`walletAccounts/${uid}`),
      runQuery({
        collectionId: "videoViewEvents",
        filters: [
          { field: "authorUid", op: "EQUAL", value: uid },
          { field: "createdAt", op: "GREATER_THAN_OR_EQUAL", value: thirtyDaysAgo },
        ],
        limit: 500,
      }).catch(() => []),
      runQuery({
        collectionId: "posts",
        filters: [
          { field: "authorId", op: "EQUAL", value: uid },
          { field: "status", op: "EQUAL", value: "active" },
        ],
        limit: 100,
      }).catch(() => []),
      runQuery({
        collectionId: "reels",
        filters: [{ field: "authorId", op: "EQUAL", value: uid }],
        limit: 100,
      }).catch(() => []),
      runQuery({
        collectionId: "creatorReferrals",
        filters: [
          { field: "referrerUid", op: "EQUAL", value: uid },
          { field: "status", op: "EQUAL", value: "verified" },
        ],
        limit: 100,
      }).catch(() => []),
    ]);

  const uData = userDoc.data;
  const followersCount = Math.max(0, Number(uData.followersCount || 0));
  const postsCount = Math.max(0, Number(uData.postsCount || 0));
  const accountStatus = String(uData.accountStatus || "active");
  const emailVerified = Boolean(uData.emailVerified);
  const createdMs = userDoc.timestamps.createdAt ?? Date.now();
  const accountAgeDays = Math.max(
    0,
    Math.floor((Date.now() - createdMs) / (24 * 3600 * 1000))
  );

  let validViews30d = 0;
  let flaggedViews30d = 0;
  for (const v of viewDocs) {
    if (v.data.isValid === true) {
      validViews30d++;
    } else {
      flaggedViews30d++;
    }
  }

  let originalVideos30d = 0;
  const thirtyDaysAgoMs = thirtyDaysAgo.getTime();
  for (const p of videoPostsDocs) {
    const isVideo = String(p.data.mediaType || "") === "video";
    const isPublic = String(p.data.visibility || "public") === "public";
    const cMs = p.timestamps.createdAt ?? 0;
    if (isVideo && isPublic && cMs >= thirtyDaysAgoMs) {
      originalVideos30d++;
    }
  }
  for (const r of reelsDocs) {
    const isPublic = String(r.data.visibility || "public") === "public";
    const ready = String(r.data.processingStatus || "ready") === "ready";
    const cMs = r.timestamps.createdAt ?? 0;
    if (isPublic && ready && cMs >= thirtyDaysAgoMs) {
      originalVideos30d++;
    }
  }

  const profileComplete =
    String(uData.fullName || "").trim().length > 0 &&
    String(uData.username || "").trim().length >= 3;
  const creatorLevel = computeCreatorLevel({
    followers: followersCount,
    validViews30d,
    totalPosts: Math.max(postsCount, reelsDocs.length),
    profileComplete,
  });

  const existingMon = monDoc.data;
  const currentStatus = String(existingMon.eligibilityStatus || "not_eligible");
  const meetsCriteria =
    followersCount >= config.minFollowers &&
    validViews30d >= config.minValidViews30d &&
    accountAgeDays >= config.minAccountAgeDays &&
    originalVideos30d >= config.minOriginalVideos30d &&
    accountStatus === "active";

  let eligibilityStatus = currentStatus;
  if (currentStatus !== "approved" && currentStatus !== "paused" && currentStatus !== "removed") {
    eligibilityStatus = meetsCriteria ? "pending_review" : "not_eligible";
  } else if (accountStatus !== "active" && currentStatus === "approved") {
    eligibilityStatus = "paused";
  }

  const giftEarningsMinorUnits = Math.max(0, Number(existingMon.giftEarningsMinorUnits || 0));
  const adRevenueEarningsMinorUnits = Math.max(0, Number(existingMon.adRevenueEarningsMinorUnits || 0));
  const awardEarningsMinorUnits = Math.max(0, Number(existingMon.awardEarningsMinorUnits || 0));
  const pendingEarningsMinorUnits = Math.max(0, Number(existingMon.pendingEarningsMinorUnits || 0));
  const heldWithdrawalMinorUnits = Math.max(0, Number(existingMon.heldWithdrawalMinorUnits || 0));
  const challengePoints = Math.max(0, Number(existingMon.challengePoints || 0));
  const referralPoints = referralDocs.reduce(
    (sum, doc) => sum + Math.max(0, Number(doc.data.pointsAwarded || 0)),
    0
  );
  const referralCode =
    String(existingMon.referralCode || "").trim() ||
    `VG-${uid.slice(0, 6).toUpperCase()}`;

  const payoutVerified = Boolean(existingMon.payoutVerified);
  const payoutFullName = String(existingMon.payoutFullName || uData.fullName || "");
  const payoutMsisdnMasked = String(existingMon.payoutMsisdnMasked || "");
  const eligibilityReason = String(
    existingMon.eligibilityReason ||
      (eligibilityStatus === "pending_review"
        ? "Criteria reached. Pending editorial and compliance review."
        : eligibilityStatus === "approved"
          ? "Approved for advertising revenue share."
          : "Keep creating original public videos to reach advertising eligibility. Gifts and challenges are available right away.")
  );
  const appealStatus = String(existingMon.appealStatus || "none");
  const appealReason = String(existingMon.appealReason || "");

  const availableMinorUnits = Math.max(0, Number(walletDoc.data.availableMinorUnits || 0));
  const pendingWalletMinor = Math.max(0, Number(walletDoc.data.pendingMinorUnits || 0));
  const totalDepositedMinorUnits = Math.max(0, Number(walletDoc.data.totalDepositedMinorUnits || 0));
  const totalWithdrawnMinorUnits = Math.max(0, Number(walletDoc.data.totalWithdrawnMinorUnits || 0));

  const profilePayload: Record<string, unknown> = {
    uid,
    eligibilityStatus,
    eligibilityReason,
    appealStatus,
    appealReason,
    creatorLevel,
    followersCount,
    validViews30d,
    flaggedViews30d,
    originalVideos30d,
    accountAgeDays,
    cleanStanding: accountStatus === "active",
    giftEarningsMinorUnits,
    adRevenueEarningsMinorUnits,
    awardEarningsMinorUnits,
    totalLifetimeEarningsMinorUnits:
      giftEarningsMinorUnits + adRevenueEarningsMinorUnits + awardEarningsMinorUnits,
    pendingEarningsMinorUnits,
    heldWithdrawalMinorUnits,
    referralPoints,
    challengePoints,
    referralCode,
    payoutVerified,
    payoutFullName,
    payoutMsisdnMasked,
    updatedAt: serverTimestamp(),
  };

  await setDoc(`creatorMonetizationProfiles/${uid}`, profilePayload, { merge: true });

  return {
    profile: {
      ...profilePayload,
      updatedAt: new Date().toISOString(),
    },
    userSummary: {
      uid,
      username: String(uData.username || ""),
      fullName: String(uData.fullName || ""),
      followersCount,
      postsCount,
      accountStatus,
      accountAgeDays,
      emailVerified,
    },
    wallet: {
      availableMinorUnits,
      pendingMinorUnits: pendingWalletMinor,
      heldWithdrawalMinorUnits,
      totalDepositedMinorUnits,
      totalWithdrawnMinorUnits,
    },
  };
}

async function ensureDefaultCompetitionsSeeded(): Promise<void> {
  const existing = await runQuery({
    collectionId: "rewardCompetitions",
    limit: 5,
  }).catch(() => []);
  if (existing.length > 0) return;

  const now = Date.now();
  const dayEnd = new Date(now + 24 * 3600 * 1000);
  const weekEnd = new Date(now + 7 * 24 * 3600 * 1000);
  const monthKey = monthKeyNow();

  const defaults: Array<Record<string, unknown>> = [
    {
      compId: "daily_comedy_prompt",
      title: "Daily Prompt: Everyday Comedy",
      cadence: "daily",
      category: "Best Comedy",
      status: "active",
      isCashReward: false,
      isFunded: true,
      fundedBudgetMinorUnits: 0,
      totalPrizePoolMinorUnits: 0,
      pointsReward: 15,
      monthKey,
      rulesSummary:
        "Share an original 15-60s comedy clip filmed this week. Free to enter; top verified entries earn recognition points and badges.",
      scoringSummary:
        "40% judges score + 30% valid engagement + 20% consistency + 10% audience vote.",
      tieBreakRule: "Higher originality score from judges breaks ties, then earlier submission timestamp.",
      prizeSummary: "15 Creator Challenge Points + Daily Spotlight badge",
      startAt: new Date(now),
      endAt: dayEnd,
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    },
    {
      compId: "daily_educator_prompt",
      title: "Daily Prompt: 60s Skill Breakdown",
      cadence: "daily",
      category: "Best Educator",
      status: "active",
      isCashReward: false,
      isFunded: true,
      fundedBudgetMinorUnits: 0,
      totalPrizePoolMinorUnits: 0,
      pointsReward: 15,
      monthKey,
      rulesSummary:
        "Teach one practical skill clearly in under 60 seconds. No re-uploads or copied slides.",
      scoringSummary:
        "40% judges score + 30% valid engagement + 20% consistency + 10% audience vote.",
      tieBreakRule: "Higher clarity and accuracy judges score breaks ties.",
      prizeSummary: "15 Creator Challenge Points + Educator badge",
      startAt: new Date(now),
      endAt: dayEnd,
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    },
    {
      compId: `weekly_overall_${monthKey}_w1`,
      title: "Weekly VideoGram Overall Award",
      cadence: "weekly",
      category: "Video of the Week",
      status: "active",
      isCashReward: true,
      isFunded: true,
      fundedBudgetMinorUnits: 665000, // KSh 6,650 funded pool
      totalPrizePoolMinorUnits: 665000,
      pointsReward: 50,
      monthKey,
      rulesSummary:
        "Free open entry for original creators in good standing. Winners are paid only from the funded weekly prize pool (1st KSh 3,000, 2nd KSh 1,500, 3rd KSh 750, 4th-10th KSh 200).",
      scoringSummary:
        "40% judges score (originality, quality, safety) + 30% valid engagement + 20% consistency + 10% rate-limited audience vote.",
      tieBreakRule:
        "Ties break by highest judges originality rating, then lowest flagged view ratio.",
      prizeSummary: "1st KSh 3,000 | 2nd KSh 1,500 | 3rd KSh 750 | 4th-10th KSh 200 (Pool: KSh 6,650 Funded)",
      prizeBreakdownMinorUnits: [300000, 150000, 75000, 20000, 20000, 20000, 20000, 20000, 20000, 20000],
      startAt: new Date(now),
      endAt: weekEnd,
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    },
  ];

  await commitWrites(
    defaults.map((c) => ({
      docPath: `rewardCompetitions/${String(c.compId)}`,
      data: c,
      merge: true,
    }))
  );
}

// =========================================================================
// USER ENDPOINTS
// =========================================================================

export async function handleGetCreatorDashboard(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = verified.ctx.uid;

  const config = await ensureGlobalMonetizationConfig();
  const state = await computeCreatorDashboardState(uid, config);

  const ledgerDocs = await runQuery({
    collectionId: "creatorEarningsLedger",
    filters: [{ field: "uid", op: "EQUAL", value: uid }],
    orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
    limit: 30,
  }).catch(() => []);

  return jsonResponse({
    ok: true,
    config,
    profile: state.profile,
    user: state.userSummary,
    wallet: state.wallet,
    recentLedger: ledgerDocs.map((d) => ({
      ...d.data,
      entryId: d.id,
      createdAt: d.timestamps.createdAt
        ? new Date(d.timestamps.createdAt).toISOString()
        : null,
    })),
  });
}

export async function handleSubmitEligibilityAppeal(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = verified.ctx.uid;

  const body = await readJsonBody<{ reason?: string }>(req);
  const reason = String(body.reason || "").trim();
  if (reason.length < 10) {
    return jsonResponse(
      { error: "Please provide at least 10 characters explaining your monetization appeal." },
      400
    );
  }

  await setDoc(
    `creatorMonetizationProfiles/${uid}`,
    {
      uid,
      appealStatus: "submitted",
      appealReason: reason.slice(0, 600),
      appealSubmittedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    },
    { merge: true }
  );

  return jsonResponse({
    ok: true,
    appealStatus: "submitted",
    message: "Your appeal has been queued for human review.",
  });
}

export async function handleRecordValidVideoView(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const viewerUid = verified.ctx.uid;

  const body = await readJsonBody<{
    contentId?: string;
    contentType?: string;
    authorUid?: string;
    watchDurationMs?: number;
  }>(req);

  const contentId = String(body.contentId || "").trim();
  const contentType = String(body.contentType || "reel").trim() === "post" ? "post" : "reel";
  let authorUid = String(body.authorUid || "").trim();
  const watchDurationMs = Math.max(0, Math.round(Number(body.watchDurationMs || 0)));

  if (!contentId) {
    return jsonResponse({ error: "contentId is required." }, 400);
  }

  if (!authorUid) {
    const doc = await getDoc(contentType === "post" ? `posts/${contentId}` : `reels/${contentId}`);
    if (doc.exists) {
      authorUid = String(doc.data.authorUid || "");
    }
  }
  if (!authorUid) {
    return jsonResponse({ error: "Content creator not found." }, 404);
  }

  const config = await ensureGlobalMonetizationConfig();
  const dayBucket = dayBucketForWindow(config.dedupeWindowHours);
  const eventId = `${viewerUid}_${contentId}_${dayBucket}`;
  const existing = await getDoc(`videoViewEvents/${eventId}`);

  if (existing.exists) {
    return jsonResponse({
      ok: true,
      counted: false,
      isValid: Boolean(existing.data.isValid),
      reason: "Already counted inside the active deduplication window.",
    });
  }

  let isValid = true;
  let flagReason = "";

  if (viewerUid === authorUid) {
    isValid = false;
    flagReason = "creator_self_view";
  } else if (watchDurationMs < config.minWatchMs) {
    isValid = false;
    flagReason = "below_minimum_watch_duration";
  }

  await setDoc(`videoViewEvents/${eventId}`, {
    eventId,
    contentId,
    contentType,
    viewerUid,
    authorUid,
    watchDurationMs,
    isValid,
    flagReason,
    dayBucket,
    createdAt: serverTimestamp(),
  });

  return jsonResponse({
    ok: true,
    counted: isValid,
    isValid,
    flagReason: flagReason || null,
  });
}

export async function handleGetGiftStoreAndReceipts(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = verified.ctx.uid;

  const [config, walletDoc, sentDocs, receivedDocs] = await Promise.all([
    ensureGlobalMonetizationConfig(),
    getDoc(`walletAccounts/${uid}`),
    runQuery({
      collectionId: "virtualGifts",
      filters: [{ field: "senderUid", op: "EQUAL", value: uid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 25,
    }).catch(() => []),
    runQuery({
      collectionId: "virtualGifts",
      filters: [{ field: "recipientUid", op: "EQUAL", value: uid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 25,
    }).catch(() => []),
  ]);

  const mapTx = (d: SupabaseDoc) => ({
    ...d.data,
    giftTxId: d.id,
    createdAt: d.timestamps.createdAt ? new Date(d.timestamps.createdAt).toISOString() : null,
  });

  const combinedMap = new Map<string, Record<string, unknown>>();
  for (const d of [...sentDocs, ...receivedDocs]) {
    combinedMap.set(d.id, mapTx(d));
  }
  const receipts = Array.from(combinedMap.values()).sort((a, b) =>
    String(b.createdAt || "").localeCompare(String(a.createdAt || ""))
  );

  return jsonResponse({
    ok: true,
    catalog: config.giftCatalog.filter((g) => g.active),
    giftCreatorSharePct: config.giftCreatorSharePct,
    giftPlatformSharePct: config.giftPlatformSharePct,
    walletAvailableMinorUnits: Math.max(0, Number(walletDoc.data.availableMinorUnits || 0)),
    receipts: receipts.slice(0, 40),
  });
}

export async function handleSendVirtualGift(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const senderUid = verified.ctx.uid;

  const body = await readJsonBody<{
    giftId?: string;
    recipientUid?: string;
    targetContentId?: string;
    quantity?: number;
    acknowledgedDisclosure?: boolean;
  }>(req);

  const giftId = String(body.giftId || "").trim();
  const recipientUid = String(body.recipientUid || "").trim();
  const targetContentId = String(body.targetContentId || "").trim();
  const quantity = Math.min(20, Math.max(1, Math.round(Number(body.quantity || 1))));

  if (!giftId || !recipientUid) {
    return jsonResponse({ error: "giftId and recipientUid are required." }, 400);
  }
  if (senderUid === recipientUid) {
    return jsonResponse({ error: "You cannot send a virtual gift to yourself." }, 400);
  }
  if (!body.acknowledgedDisclosure) {
    return jsonResponse(
      { error: "Please review and confirm the creator/platform gift split disclosure before sending." },
      400
    );
  }

  const config = await ensureGlobalMonetizationConfig();
  const giftItem = config.giftCatalog.find((g) => g.giftId === giftId && g.active);
  if (!giftItem) {
    return jsonResponse({ error: "Selected gift is not currently available." }, 404);
  }

  const recipientDoc = await getDoc(`users/${recipientUid}`);
  if (!recipientDoc.exists) {
    return jsonResponse({ error: "Recipient creator account was not found." }, 404);
  }
  if (String(recipientDoc.data.accountStatus || "active") === "suspended") {
    return jsonResponse({ error: "Recipient creator account cannot receive gifts right now." }, 403);
  }

  const grossMinorUnits = giftItem.priceMinorUnits * quantity;
  const feeMinorUnits = giftItem.feeMinorUnits * quantity;
  const netMinorUnits = Math.max(0, grossMinorUnits - feeMinorUnits);
  const creatorShareMinorUnits = Math.floor((netMinorUnits * config.giftCreatorSharePct) / 100);
  const platformShareMinorUnits = netMinorUnits - creatorShareMinorUnits;

  const recipientName = String(
    recipientDoc.data.fullName || recipientDoc.data.username || "Creator"
  );

  for (let attempt = 0; attempt < 3; attempt++) {
    const [senderWallet, recipientWallet, recipientMon] = await Promise.all([
      getDoc(`walletAccounts/${senderUid}`),
      getDoc(`walletAccounts/${recipientUid}`),
      getDoc(`creatorMonetizationProfiles/${recipientUid}`),
    ]);

    if (String(senderWallet.data.status || "active") === "frozen") {
      return jsonResponse({ error: "Your wallet is currently frozen." }, 403);
    }

    const senderAvail = Math.max(0, Number(senderWallet.data.availableMinorUnits || 0));
    if (senderAvail < grossMinorUnits) {
      return jsonResponse(
        {
          error: `Insufficient VideoGram Wallet balance. Needed KSh ${(grossMinorUnits / 100).toFixed(2)}, available KSh ${(senderAvail / 100).toFixed(2)}. Please top up via M-Pesa first.`,
          code: "INSUFFICIENT_WALLET_BALANCE",
          requiredMinorUnits: grossMinorUnits,
          availableMinorUnits: senderAvail,
        },
        409
      );
    }

    const recipientAvail = Math.max(0, Number(recipientWallet.data.availableMinorUnits || 0));
    const prevGiftEarnings = Math.max(0, Number(recipientMon.data.giftEarningsMinorUnits || 0));
    const prevAdEarnings = Math.max(0, Number(recipientMon.data.adRevenueEarningsMinorUnits || 0));
    const prevAwardEarnings = Math.max(0, Number(recipientMon.data.awardEarningsMinorUnits || 0));

    const giftTxId = newAutoId();
    const senderLedgerId = newAutoId();
    const recipientLedgerId = newAutoId();
    const creatorEarningsId = newAutoId();
    const platformLedgerId = newAutoId();

    const nextSenderAvail = senderAvail - grossMinorUnits;
    const nextRecipientAvail = recipientAvail + creatorShareMinorUnits;
    const nextGiftEarnings = prevGiftEarnings + creatorShareMinorUnits;

    try {
      await commitWrites([
        {
          docPath: `walletAccounts/${senderUid}`,
          data: {
            uid: senderUid,
            currency: "KES",
            availableMinorUnits: nextSenderAvail,
            updatedAt: serverTimestamp(),
          },
          merge: true,
          precondition: senderWallet.exists
            ? { updateTime: senderWallet.updateTime }
            : { exists: false },
        },
        {
          docPath: `walletAccounts/${recipientUid}`,
          data: {
            uid: recipientUid,
            currency: "KES",
            availableMinorUnits: nextRecipientAvail,
            pendingMinorUnits: Math.max(0, Number(recipientWallet.data.pendingMinorUnits || 0)),
            status: String(recipientWallet.data.status || "active"),
            updatedAt: serverTimestamp(),
          },
          merge: true,
          precondition: recipientWallet.exists
            ? { updateTime: recipientWallet.updateTime }
            : { exists: false },
        },
        {
          docPath: `creatorMonetizationProfiles/${recipientUid}`,
          data: {
            uid: recipientUid,
            giftEarningsMinorUnits: nextGiftEarnings,
            totalLifetimeEarningsMinorUnits:
              nextGiftEarnings + prevAdEarnings + prevAwardEarnings,
            updatedAt: serverTimestamp(),
          },
          merge: true,
          precondition: recipientMon.exists
            ? { updateTime: recipientMon.updateTime }
            : { exists: false },
        },
        {
          docPath: `virtualGifts/${giftTxId}`,
          data: {
            giftTxId,
            giftId: giftItem.giftId,
            giftName: giftItem.name,
            quantity,
            senderUid,
            senderName: verified.ctx.displayName,
            recipientUid,
            recipientName,
            targetContentId: targetContentId || null,
            grossMinorUnits,
            feeMinorUnits,
            netMinorUnits,
            creatorShareMinorUnits,
            platformShareMinorUnits,
            creatorSharePct: config.giftCreatorSharePct,
            platformSharePct: config.giftPlatformSharePct,
            status: "completed",
            createdAt: serverTimestamp(),
          },
        },
        {
          docPath: `walletLedger/${senderLedgerId}`,
          data: {
            entryId: senderLedgerId,
            uid: senderUid,
            transactionId: giftTxId,
            entryType: "debit",
            amountMinorUnits: grossMinorUnits,
            balanceBeforeMinorUnits: senderAvail,
            balanceAfterMinorUnits: nextSenderAvail,
            reference: giftTxId,
            description: `Sent ${quantity}x ${giftItem.name} gift to ${recipientName}`,
            createdByUid: senderUid,
            createdAt: serverTimestamp(),
          },
        },
        {
          docPath: `walletLedger/${recipientLedgerId}`,
          data: {
            entryId: recipientLedgerId,
            uid: recipientUid,
            transactionId: giftTxId,
            entryType: "credit",
            amountMinorUnits: creatorShareMinorUnits,
            balanceBeforeMinorUnits: recipientAvail,
            balanceAfterMinorUnits: nextRecipientAvail,
            reference: giftTxId,
            description: `Received ${quantity}x ${giftItem.name} (${config.giftCreatorSharePct}% creator share)`,
            createdByUid: senderUid,
            createdAt: serverTimestamp(),
          },
        },
        {
          docPath: `creatorEarningsLedger/${creatorEarningsId}`,
          data: {
            entryId: creatorEarningsId,
            uid: recipientUid,
            category: "gift_creator_credit",
            status: "confirmed",
            amountMinorUnits: creatorShareMinorUnits,
            referenceId: giftTxId,
            description: `${quantity}x ${giftItem.name} from ${verified.ctx.displayName} (${config.giftCreatorSharePct}% of net KSh ${(netMinorUnits / 100).toFixed(2)})`,
            createdAt: serverTimestamp(),
          },
        },
        {
          docPath: `creatorEarningsLedger/${platformLedgerId}`,
          data: {
            entryId: platformLedgerId,
            uid: "platform",
            category: "gift_platform_share",
            status: "confirmed",
            amountMinorUnits: platformShareMinorUnits,
            referenceId: giftTxId,
            description: `Platform share (${config.giftPlatformSharePct}%) on ${quantity}x ${giftItem.name}`,
            createdAt: serverTimestamp(),
          },
        },
      ]);

      await dispatchUserNotification({
        recipientUid,
        eventId: `gift_${giftTxId}`,
        category: "gift",
        title: `You received ${quantity}x ${giftItem.name}!`,
        body: `${verified.ctx.displayName} sent you a ${giftItem.name}. Creator share credited: KSh ${(creatorShareMinorUnits / 100).toFixed(2)}.`,
        actorUid: senderUid,
        actorName: verified.ctx.displayName,
        referenceId: giftTxId,
        deepLink: "videogram://rewards",
      }).catch(() => undefined);

      return jsonResponse({
        ok: true,
        receipt: {
          giftTxId,
          giftId: giftItem.giftId,
          giftName: giftItem.name,
          quantity,
          senderUid,
          recipientUid,
          recipientName,
          grossMinorUnits,
          feeMinorUnits,
          netMinorUnits,
          creatorShareMinorUnits,
          platformShareMinorUnits,
          status: "completed",
        },
        senderAvailableMinorUnits: nextSenderAvail,
      });
    } catch (err) {
      if (err instanceof SupabaseConflictError && attempt < 2) {
        continue;
      }
      throw err;
    }
  }

  return jsonResponse({ error: "Please retry sending your gift." }, 409);
}

export async function handleGetRewardsHubAndLeaderboards(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = verified.ctx.uid;

  await ensureDefaultCompetitionsSeeded();
  const body = await readJsonBody<{ competitionId?: string }>(req);

  const [config, compsDocs, entriesDocs, monDoc, myVotes] = await Promise.all([
    ensureGlobalMonetizationConfig(),
    runQuery({
      collectionId: "rewardCompetitions",
      limit: 30,
    }).catch(() => []),
    runQuery({
      collectionId: "rewardEntries",
      filters: body.competitionId
        ? [{ field: "competitionId", op: "EQUAL", value: body.competitionId }]
        : undefined,
      limit: 120,
    }).catch(() => []),
    getDoc(`creatorMonetizationProfiles/${uid}`),
    runQuery({
      collectionId: "rewardVotes",
      filters: [{ field: "voterUid", op: "EQUAL", value: uid }],
      limit: 50,
    }).catch(() => []),
  ]);

  const visibleComps = compsDocs
    .filter((d) => ["active", "judging", "completed"].includes(String(d.data.status || "")))
    .map((d) => ({
      ...d.data,
      compId: d.id,
      startAt: d.timestamps.startAt ? new Date(d.timestamps.startAt).toISOString() : null,
      endAt: d.timestamps.endAt ? new Date(d.timestamps.endAt).toISOString() : null,
    }));

  const entriesByComp: Record<string, Array<Record<string, unknown>>> = {};
  for (const d of entriesDocs) {
    const cid = String(d.data.competitionId || "");
    if (!entriesByComp[cid]) entriesByComp[cid] = [];
    entriesByComp[cid].push({
      ...d.data,
      entryId: d.id,
    });
  }
  for (const cid of Object.keys(entriesByComp)) {
    entriesByComp[cid].sort((a, b) => Number(b.totalScore || 0) - Number(a.totalScore || 0));
    entriesByComp[cid].forEach((e, idx) => {
      e.rank = idx + 1;
    });
  }

  return jsonResponse({
    ok: true,
    competitions: visibleComps,
    entriesByCompetition: entriesByComp,
    votedCompetitionIds: myVotes.map((v) => String(v.data.competitionId || "")),
    myChallengePoints: Number(monDoc.data.challengePoints || 0),
    myReferralPoints: Number(monDoc.data.referralPoints || 0),
    myReferralCode: String(monDoc.data.referralCode || `VG-${uid.slice(0, 6).toUpperCase()}`),
    monthlyMaxRewardsBudgetMinorUnits: config.monthlyMaxRewardsBudgetMinorUnits,
  });
}

export async function handleEnterRewardCompetition(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = verified.ctx.uid;

  const body = await readJsonBody<{ competitionId?: string; contentId?: string }>(req);
  const compId = String(body.competitionId || "").trim();
  const contentId = String(body.contentId || "").trim();
  if (!compId) {
    return jsonResponse({ error: "competitionId is required." }, 400);
  }

  const [compDoc, userDoc, monDoc] = await Promise.all([
    getDoc(`rewardCompetitions/${compId}`),
    getDoc(`users/${uid}`),
    getDoc(`creatorMonetizationProfiles/${uid}`),
  ]);

  if (!compDoc.exists) {
    return jsonResponse({ error: "Competition not found." }, 404);
  }
  if (String(compDoc.data.status || "") !== "active") {
    return jsonResponse({ error: "This competition is not open for new entries." }, 400);
  }
  if (compDoc.data.isCashReward && !compDoc.data.isFunded) {
    return jsonResponse({ error: "This competition is awaiting prize funding." }, 400);
  }
  if (String(userDoc.data.accountStatus || "active") !== "active") {
    return jsonResponse({ error: "Restricted accounts cannot enter competitions." }, 403);
  }

  const entryId = `${compId}_${uid}`;
  const existingEntry = await getDoc(`rewardEntries/${entryId}`);
  if (existingEntry.exists) {
    return jsonResponse({
      ok: true,
      alreadyEntered: true,
      entry: existingEntry.data,
    });
  }

  const validViews30d = Math.max(0, Number(monDoc.data.validViews30d || 0));
  const originalVideos30d = Math.max(0, Number(monDoc.data.originalVideos30d || 0));
  const engagementScore = Math.min(100, roundScore((validViews30d / 200) * 100));
  const consistencyScore = Math.min(100, roundScore((originalVideos30d / 10) * 100));
  const judgesScore = 70; // Initial editorial baseline before judging panel review
  const audienceVoteScore = 0;
  const totalScore = computeWeightedScore({
    judgesScore,
    engagementScore,
    consistencyScore,
    audienceVoteScore,
  });

  const entryPayload: Record<string, unknown> = {
    entryId,
    competitionId: compId,
    // reward_entries uses the canonical Postgres columns uid/username/full_name.
    uid,
    username: String(userDoc.data.username || verified.ctx.displayName),
    fullName: String(userDoc.data.fullName || verified.ctx.displayName),
    judgesScore,
    engagementScore,
    consistencyScore,
    audienceVoteScore,
    audienceVoteCount: 0,
    totalScore,
    rank: 1,
    flaggedAnomaly: false,
    prizeAwardedMinorUnits: 0,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  };

  const pointsEarned =
    String(compDoc.data.cadence || "") === "daily"
      ? Math.max(5, Number(compDoc.data.pointsReward || 15))
      : 0;

  const writes: Array<{
    docPath: string;
    data: Record<string, unknown>;
    merge?: boolean;
  }> = [{ docPath: `rewardEntries/${entryId}`, data: entryPayload }];

  if (pointsEarned > 0) {
    const prevPoints = Math.max(0, Number(monDoc.data.challengePoints || 0));
    writes.push({
      docPath: `creatorMonetizationProfiles/${uid}`,
      data: {
        uid,
        challengePoints: prevPoints + pointsEarned,
        updatedAt: serverTimestamp(),
      },
      merge: true,
    });
  }

  await commitWrites(writes);

  return jsonResponse({
    ok: true,
    alreadyEntered: false,
    pointsEarned,
    entry: entryPayload,
  });
}

export async function handleCastRewardVote(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const voterUid = verified.ctx.uid;

  const body = await readJsonBody<{ competitionId?: string; entryId?: string }>(req);
  const compId = String(body.competitionId || "").trim();
  const entryId = String(body.entryId || "").trim();

  if (!compId || !entryId) {
    return jsonResponse({ error: "competitionId and entryId are required." }, 400);
  }

  const voteId = `${compId}_${voterUid}`;
  const [existingVote, entryDoc, compDoc] = await Promise.all([
    getDoc(`rewardVotes/${voteId}`),
    getDoc(`rewardEntries/${entryId}`),
    getDoc(`rewardCompetitions/${compId}`),
  ]);

  if (existingVote.exists) {
    return jsonResponse(
      { error: "You have already cast your rate-limited vote in this competition." },
      409
    );
  }
  if (!entryDoc.exists) {
    return jsonResponse({ error: "Competition entry not found." }, 404);
  }
  if (String(compDoc.data.status || "") !== "active") {
    return jsonResponse({ error: "Voting is closed for this competition." }, 400);
  }
  if (String(entryDoc.data.uid || entryDoc.data.creatorUid || "") === voterUid) {
    return jsonResponse({ error: "You cannot vote for your own entry." }, 400);
  }

  const nextVoteCount = Math.max(0, Number(entryDoc.data.audienceVoteCount || 0)) + 1;
  const nextAudienceScore = Math.min(100, nextVoteCount * 10);
  const nextTotalScore = computeWeightedScore({
    judgesScore: Number(entryDoc.data.judgesScore || 0),
    engagementScore: Number(entryDoc.data.engagementScore || 0),
    consistencyScore: Number(entryDoc.data.consistencyScore || 0),
    audienceVoteScore: nextAudienceScore,
  });

  await commitWrites([
    {
      docPath: `rewardVotes/${voteId}`,
      data: {
        voteId,
        competitionId: compId,
        entryId,
        voterUid,
        createdAt: serverTimestamp(),
      },
      precondition: { exists: false },
    },
    {
      docPath: `rewardEntries/${entryId}`,
      data: {
        audienceVoteCount: nextVoteCount,
        audienceVoteScore: nextAudienceScore,
        totalScore: nextTotalScore,
        updatedAt: serverTimestamp(),
      },
      merge: true,
    },
  ]);

  return jsonResponse({
    ok: true,
    entryId,
    audienceVoteCount: nextVoteCount,
    totalScore: nextTotalScore,
  });
}

export async function handleClaimReferralCode(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const referredUid = verified.ctx.uid;

  const body = await readJsonBody<{ referralCode?: string }>(req);
  const code = String(body.referralCode || "").trim().toUpperCase();
  if (!code.startsWith("VG-") || code.length < 6) {
    return jsonResponse({ error: "Enter a valid VideoGram referral code (example: VG-ABC123)." }, 400);
  }

  const existingClaim = await getDoc(`creatorReferrals/ref_${referredUid}`);
  if (existingClaim.exists) {
    return jsonResponse({ error: "You have already redeemed a referral invitation." }, 409);
  }

  const [referredUserDoc, referrerMatches] = await Promise.all([
    getDoc(`users/${referredUid}`),
    runQuery({
      collectionId: "creatorMonetizationProfiles",
      filters: [{ field: "referralCode", op: "EQUAL", value: code }],
      limit: 1,
    }),
  ]);

  if (referrerMatches.length === 0) {
    return jsonResponse({ error: "Referral code not found." }, 404);
  }
  const referrerUid = referrerMatches[0].id;
  if (referrerUid === referredUid) {
    return jsonResponse({ error: "You cannot claim your own referral code." }, 400);
  }

  const uData = referredUserDoc.data;
  const postsCount = Math.max(0, Number(uData.postsCount || 0));
  const reelsCount = await countQuery({
    collectionId: "reels",
    filters: [{ field: "authorUid", op: "EQUAL", value: referredUid }],
  });
  const profileCompleted =
    String(uData.fullName || "").trim().length > 0 &&
    String(uData.username || "").trim().length >= 3;

  if (!profileCompleted || postsCount + reelsCount < 1) {
    return jsonResponse(
      {
        error:
          "Complete your profile and publish at least one original post or reel to verify this referral.",
      },
      400
    );
  }

  const config = await ensureGlobalMonetizationConfig();
  const monthKey = monthKeyNow();
  const referrerMonthlyRefs = await runQuery({
    collectionId: "creatorReferrals",
    filters: [
      { field: "referrerUid", op: "EQUAL", value: referrerUid },
      { field: "monthKey", op: "EQUAL", value: monthKey },
      { field: "status", op: "EQUAL", value: "verified" },
    ],
    limit: 50,
  }).catch(() => []);

  const currentMonthPoints = referrerMonthlyRefs.reduce(
    (s, d) => s + Math.max(0, Number(d.data.pointsAwarded || 0)),
    0
  );
  if (currentMonthPoints >= config.referralMonthlyPointsCap) {
    return jsonResponse(
      { error: "The inviting creator has reached the monthly referral points cap." },
      400
    );
  }

  const pts = Math.min(
    config.referralPointsPerVerifiedInvite,
    config.referralMonthlyPointsCap - currentMonthPoints
  );
  const prevRefPts = Math.max(0, Number(referrerMatches[0].data.referralPoints || 0));

  await commitWrites([
    {
      docPath: `creatorReferrals/ref_${referredUid}`,
      data: {
        referralId: `ref_${referredUid}`,
        referrerUid,
        referredUid,
        referralCode: code,
        pointsAwarded: pts,
        monthKey,
        status: "verified",
        createdAt: serverTimestamp(),
      },
      precondition: { exists: false },
    },
    {
      docPath: `creatorMonetizationProfiles/${referrerUid}`,
      data: {
        uid: referrerUid,
        referralPoints: prevRefPts + pts,
        updatedAt: serverTimestamp(),
      },
      merge: true,
    },
  ]);

  await dispatchUserNotification({
    recipientUid: referrerUid,
    eventId: `ref_${referredUid}`,
    category: "creator_rewards",
    title: "Referral verified",
    body: `Your invited creator published their first post. +${pts} referral points added.`,
    actorUid: referredUid,
    actorName: verified.ctx.displayName,
    deepLink: "videogram://rewards",
  }).catch(() => undefined);

  return jsonResponse({
    ok: true,
    pointsAwarded: pts,
    message: `Referral verified! ${pts} points awarded to inviting creator.`,
  });
}

// =========================================================================
// CREATOR M-PESA WITHDRAWALS
// =========================================================================

export async function handleGetWithdrawals(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = verified.ctx.uid;

  const [config, walletDoc, monDoc, withdrawalDocs] = await Promise.all([
    ensureGlobalMonetizationConfig(),
    getDoc(`walletAccounts/${uid}`),
    getDoc(`creatorMonetizationProfiles/${uid}`),
    runQuery({
      collectionId: "withdrawalRequests",
      filters: [{ field: "uid", op: "EQUAL", value: uid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 30,
    }).catch(() => []),
  ]);

  return jsonResponse({
    ok: true,
    minWithdrawalMinorUnits: config.minWithdrawalMinorUnits,
    withdrawalFeeFlatMinorUnits: config.withdrawalFeeFlatMinorUnits,
    processingTargetText: "1–3 business days after approval (target, not a guarantee)",
    walletAvailableMinorUnits: Math.max(0, Number(walletDoc.data.availableMinorUnits || 0)),
    pendingEarningsMinorUnits: Math.max(0, Number(monDoc.data.pendingEarningsMinorUnits || 0)),
    heldWithdrawalMinorUnits: Math.max(0, Number(monDoc.data.heldWithdrawalMinorUnits || 0)),
    payoutFullName: String(monDoc.data.payoutFullName || ""),
    payoutMsisdnMasked: String(monDoc.data.payoutMsisdnMasked || ""),
    payoutVerified: Boolean(monDoc.data.payoutVerified),
    withdrawals: withdrawalDocs.map((d) => ({
      ...d.data,
      withdrawalId: d.id,
      createdAt: d.timestamps.createdAt ? new Date(d.timestamps.createdAt).toISOString() : null,
      updatedAt: d.timestamps.updatedAt ? new Date(d.timestamps.updatedAt).toISOString() : null,
    })),
  });
}

export async function handleRequestMpesaWithdrawal(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = verified.ctx.uid;

  const body = await readJsonBody<{
    amountKes?: number;
    amountMinorUnits?: number;
    phoneNumber?: string;
    payoutFullName?: string;
  }>(req);

  const config = await ensureGlobalMonetizationConfig();
  const grossMinorUnits =
    typeof body.amountMinorUnits === "number" && body.amountMinorUnits > 0
      ? Math.round(body.amountMinorUnits)
      : Math.round(Number(body.amountKes || 0) * 100);

  if (grossMinorUnits < config.minWithdrawalMinorUnits) {
    return jsonResponse(
      {
        error: `Minimum M-Pesa withdrawal is KSh ${(config.minWithdrawalMinorUnits / 100).toFixed(0)}.`,
      },
      400
    );
  }

  const msisdn = normalizeKenyaMsisdn(String(body.phoneNumber || ""));
  if (!msisdn) {
    return jsonResponse(
      { error: "Enter a valid Kenyan M-Pesa number (07XXXXXXXX, 01XXXXXXXX, or 2547XXXXXXXX)." },
      400
    );
  }

  const payoutFullName = String(body.payoutFullName || "").trim();
  if (payoutFullName.length < 3) {
    return jsonResponse(
      { error: "Enter the full legal name registered on your M-Pesa line." },
      400
    );
  }

  const feeMinorUnits = Math.min(grossMinorUnits - 100, config.withdrawalFeeFlatMinorUnits);
  const netPayoutMinorUnits = grossMinorUnits - feeMinorUnits;
  const msisdnMasked = maskMsisdn(msisdn);

  for (let attempt = 0; attempt < 3; attempt++) {
    const [walletDoc, monDoc] = await Promise.all([
      getDoc(`walletAccounts/${uid}`),
      getDoc(`creatorMonetizationProfiles/${uid}`),
    ]);

    if (String(walletDoc.data.status || "active") === "frozen") {
      return jsonResponse({ error: "Wallet is currently restricted for payouts." }, 403);
    }

    const avail = Math.max(0, Number(walletDoc.data.availableMinorUnits || 0));
    if (avail < grossMinorUnits) {
      return jsonResponse(
        {
          error: `Insufficient confirmed balance. Available KSh ${(avail / 100).toFixed(2)}, requested KSh ${(grossMinorUnits / 100).toFixed(2)}.`,
        },
        409
      );
    }

    const nextAvail = avail - grossMinorUnits;
    const prevHeld = Math.max(0, Number(monDoc.data.heldWithdrawalMinorUnits || 0));
    const nextHeld = prevHeld + grossMinorUnits;
    const withdrawalId = newAutoId();
    const walletLedgerId = newAutoId();
    const creatorLedgerId = newAutoId();

    try {
      await commitWrites([
        {
          docPath: `walletAccounts/${uid}`,
          data: {
            uid,
            currency: "KES",
            availableMinorUnits: nextAvail,
            updatedAt: serverTimestamp(),
          },
          merge: true,
          precondition: walletDoc.exists
            ? { updateTime: walletDoc.updateTime }
            : { exists: false },
        },
        {
          docPath: `creatorMonetizationProfiles/${uid}`,
          data: {
            uid,
            heldWithdrawalMinorUnits: nextHeld,
            payoutFullName: payoutFullName.slice(0, 80),
            payoutMsisdnMasked: msisdnMasked,
            // A user-provided name and phone number are not proof of identity; finance must verify separately.
            payoutVerified: false,
            updatedAt: serverTimestamp(),
          },
          merge: true,
          precondition: monDoc.exists
            ? { updateTime: monDoc.updateTime }
            : { exists: false },
        },
        {
          docPath: `withdrawalRequests/${withdrawalId}`,
          data: {
            withdrawalId,
            uid,
            payoutFullName: payoutFullName.slice(0, 80),
            msisdnMasked,
            grossAmountMinorUnits: grossMinorUnits,
            feeMinorUnits,
            netPayoutMinorUnits,
            status: "requested",
            providerReference: "",
            statusReason: "Submitted for identity match and finance review (target: 1-3 business days).",
            createdAt: serverTimestamp(),
            updatedAt: serverTimestamp(),
          },
          precondition: { exists: false },
        },
        {
          docPath: `walletLedger/${walletLedgerId}`,
          data: {
            entryId: walletLedgerId,
            uid,
            transactionId: withdrawalId,
            entryType: "debit",
            amountMinorUnits: grossMinorUnits,
            balanceBeforeMinorUnits: avail,
            balanceAfterMinorUnits: nextAvail,
            reference: withdrawalId,
            description: `M-Pesa withdrawal hold (${msisdnMasked})`,
            createdByUid: uid,
            createdAt: serverTimestamp(),
          },
        },
        {
          docPath: `creatorEarningsLedger/${creatorLedgerId}`,
          data: {
            entryId: creatorLedgerId,
            uid,
            category: "withdrawal_hold",
            status: "confirmed",
            amountMinorUnits: -grossMinorUnits,
            referenceId: withdrawalId,
            description: `Withdrawal requested to ${msisdnMasked} (Net KSh ${(netPayoutMinorUnits / 100).toFixed(2)})`,
            createdAt: serverTimestamp(),
          },
        },
      ]);

      await dispatchUserNotification({
        recipientUid: uid,
        eventId: `wd_req_${withdrawalId}`,
        category: "withdrawal",
        title: "M-Pesa withdrawal requested",
        body: `Request for KSh ${(netPayoutMinorUnits / 100).toFixed(2)} to ${msisdnMasked} received. Target payout: 1-3 business days after approval.`,
        actorUid: uid,
        actorName: verified.ctx.displayName,
        referenceId: withdrawalId,
        deepLink: "videogram://withdrawals",
      }).catch(() => undefined);

      return jsonResponse({
        ok: true,
        withdrawal: {
          withdrawalId,
          uid,
          payoutFullName,
          msisdnMasked,
          grossAmountMinorUnits: grossMinorUnits,
          feeMinorUnits,
          netPayoutMinorUnits,
          status: "requested",
        },
        walletAvailableMinorUnits: nextAvail,
      });
    } catch (err) {
      if (err instanceof SupabaseConflictError && attempt < 2) continue;
      throw err;
    }
  }

  return jsonResponse({ error: "Please retry submitting your withdrawal." }, 409);
}

// =========================================================================
// ADMIN CREATOR MONETIZATION CONSOLE ENDPOINTS
// =========================================================================

export async function handleAdminGetMonetizationOverview(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.view");
  if (auth.error || !auth.ctx) return auth.error!;

  await ensureDefaultCompetitionsSeeded();
  const monthKey = monthKeyNow();

  const [config, creatorDocs, compDocs, entryDocs, withdrawalDocs, adCyclesDocs, viewAnomalyDocs] =
    await Promise.all([
      ensureGlobalMonetizationConfig(),
      runQuery({
        collectionId: "creatorMonetizationProfiles",
        limit: 80,
      }).catch(() => []),
      runQuery({
        collectionId: "rewardCompetitions",
        limit: 50,
      }).catch(() => []),
      runQuery({
        collectionId: "rewardEntries",
        limit: 100,
      }).catch(() => []),
      runQuery({
        collectionId: "withdrawalRequests",
        orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
        limit: 60,
      }).catch(() => []),
      runQuery({
        collectionId: "adRevenueCycles",
        limit: 20,
      }).catch(() => []),
      runQuery({
        collectionId: "videoViewEvents",
        filters: [{ field: "isValid", op: "EQUAL", value: false }],
        limit: 50,
      }).catch(() => []),
    ]);

  let monthlyCommittedBudgetMinorUnits = 0;
  for (const c of compDocs) {
    const st = String(c.data.status || "");
    if (
      c.data.isCashReward === true &&
      String(c.data.monthKey || monthKey) === monthKey &&
      st !== "paused"
    ) {
      monthlyCommittedBudgetMinorUnits += Math.max(
        0,
        Number(c.data.totalPrizePoolMinorUnits || 0)
      );
    }
  }

  return jsonResponse({
    ok: true,
    config,
    monthKey,
    monthlyCommittedBudgetMinorUnits,
    monthlyRemainingBudgetMinorUnits: Math.max(
      0,
      config.monthlyMaxRewardsBudgetMinorUnits - monthlyCommittedBudgetMinorUnits
    ),
    creators: creatorDocs.map((d) => ({ ...d.data, uid: d.id })),
    competitions: compDocs.map((d) => ({
      ...d.data,
      compId: d.id,
      startAt: d.timestamps.startAt ? new Date(d.timestamps.startAt).toISOString() : null,
      endAt: d.timestamps.endAt ? new Date(d.timestamps.endAt).toISOString() : null,
    })),
    entries: entryDocs.map((d) => ({ ...d.data, entryId: d.id })),
    withdrawals: withdrawalDocs.map((d) => ({
      ...d.data,
      withdrawalId: d.id,
      createdAt: d.timestamps.createdAt ? new Date(d.timestamps.createdAt).toISOString() : null,
    })),
    adCycles: adCyclesDocs.map((d) => ({ ...d.data, cycleId: d.id })),
    flaggedViewAnomaliesCount: viewAnomalyDocs.length,
  });
}

export async function handleAdminUpdateMonetizationConfig(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.manage");
  if (auth.error || !auth.ctx) return auth.error!;

  const body = await readJsonBody<Partial<MonetizationConfigData> & { reason?: string }>(req);
  const current = await ensureGlobalMonetizationConfig();

  const nextGiftCreator = Math.min(
    95,
    Math.max(10, Math.round(Number(body.giftCreatorSharePct ?? current.giftCreatorSharePct)))
  );
  const nextAdCreator = Math.min(
    90,
    Math.max(5, Math.round(Number(body.adCreatorPoolPct ?? current.adCreatorPoolPct)))
  );

  const updated: MonetizationConfigData = {
    minFollowers: Math.max(1, Math.round(Number(body.minFollowers ?? current.minFollowers))),
    minValidViews30d: Math.max(1, Math.round(Number(body.minValidViews30d ?? current.minValidViews30d))),
    minAccountAgeDays: Math.max(1, Math.round(Number(body.minAccountAgeDays ?? current.minAccountAgeDays))),
    minOriginalVideos30d: Math.max(1, Math.round(Number(body.minOriginalVideos30d ?? current.minOriginalVideos30d))),
    minWatchMs: Math.max(1000, Math.round(Number(body.minWatchMs ?? current.minWatchMs))),
    dedupeWindowHours: Math.max(1, Math.round(Number(body.dedupeWindowHours ?? current.dedupeWindowHours))),
    giftCreatorSharePct: nextGiftCreator,
    giftPlatformSharePct: 100 - nextGiftCreator,
    adCreatorPoolPct: nextAdCreator,
    adPlatformSharePct: 100 - nextAdCreator,
    minWithdrawalMinorUnits: Math.max(
      1000,
      Math.round(Number(body.minWithdrawalMinorUnits ?? current.minWithdrawalMinorUnits))
    ),
    withdrawalFeeFlatMinorUnits: Math.max(
      0,
      Math.round(Number(body.withdrawalFeeFlatMinorUnits ?? current.withdrawalFeeFlatMinorUnits))
    ),
    monthlyMaxRewardsBudgetMinorUnits: Math.max(
      100000,
      Math.round(
        Number(body.monthlyMaxRewardsBudgetMinorUnits ?? current.monthlyMaxRewardsBudgetMinorUnits)
      )
    ),
    referralPointsPerVerifiedInvite: Math.max(
      1,
      Math.round(Number(body.referralPointsPerVerifiedInvite ?? current.referralPointsPerVerifiedInvite))
    ),
    referralMonthlyPointsCap: Math.max(
      10,
      Math.round(Number(body.referralMonthlyPointsCap ?? current.referralMonthlyPointsCap))
    ),
    giftCatalog: Array.isArray(body.giftCatalog)
      ? parseGiftCatalog(body.giftCatalog)
      : current.giftCatalog,
  };

  await setDoc(CONFIG_DOC_PATH, { ...updated, updatedAt: serverTimestamp() });
  await writeAdminAuditLog({
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    actorRole: auth.ctx.role,
    actionType: "update_monetization_config",
    category: "rewards",
    targetCollection: "monetizationConfig",
    targetId: "global",
    reason: String(body.reason || "Updated creator rewards & monetization configuration"),
    afterSummary: {
      giftCreatorSharePct: updated.giftCreatorSharePct,
      adCreatorPoolPct: updated.adCreatorPoolPct,
      minWithdrawalMinorUnits: updated.minWithdrawalMinorUnits,
      monthlyMaxRewardsBudgetMinorUnits: updated.monthlyMaxRewardsBudgetMinorUnits,
    },
  });

  return jsonResponse({ ok: true, config: updated });
}

export async function handleAdminReviewCreatorEligibility(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.manage");
  if (auth.error || !auth.ctx) return auth.error!;

  const body = await readJsonBody<{
    targetUid?: string;
    decision?: string;
    reason?: string;
  }>(req);

  const targetUid = String(body.targetUid || "").trim();
  const decision = String(body.decision || "").trim();
  const reason = String(body.reason || "").trim();

  if (!targetUid || !["approved", "paused", "removed", "not_eligible"].includes(decision)) {
    return jsonResponse({ error: "targetUid and valid decision are required." }, 400);
  }
  if (reason.length < 4) {
    return jsonResponse({ error: "A recorded decision reason is required." }, 400);
  }

  const appealStatus = decision === "approved" ? "resolved_approved" : "reviewed";

  await setDoc(
    `creatorMonetizationProfiles/${targetUid}`,
    {
      uid: targetUid,
      eligibilityStatus: decision,
      eligibilityReason: reason.slice(0, 400),
      appealStatus,
      reviewedByUid: auth.ctx.uid,
      reviewedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    },
    { merge: true }
  );

  await writeAdminAuditLog({
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    actorRole: auth.ctx.role,
    actionType: "review_creator_eligibility",
    category: "rewards",
    targetCollection: "creatorMonetizationProfiles",
    targetId: targetUid,
    targetUid,
    reason,
    afterSummary: { eligibilityStatus: decision },
  });

  await dispatchUserNotification({
    recipientUid: targetUid,
    eventId: `elig_${targetUid}_${Date.now()}`,
    category: "creator_rewards",
    title: "Creator monetization status updated",
    body: `Status: ${decision.replace("_", " ").toUpperCase()}. ${reason}`,
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    deepLink: "videogram://rewards",
  }).catch(() => undefined);

  return jsonResponse({ ok: true, targetUid, eligibilityStatus: decision });
}

export async function handleAdminCreateOrPublishCompetition(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.manage");
  if (auth.error || !auth.ctx) return auth.error!;

  const body = await readJsonBody<{
    compId?: string;
    title?: string;
    cadence?: string;
    category?: string;
    isCashReward?: boolean;
    fundedBudgetMinorUnits?: number;
    totalPrizePoolMinorUnits?: number;
    publishNow?: boolean;
    rulesSummary?: string;
    tieBreakRule?: string;
    durationDays?: number;
  }>(req);

  const compId = String(body.compId || "").trim() || newAutoId();
  const title = String(body.title || "").trim();
  const cadence = ["daily", "weekly", "monthly"].includes(String(body.cadence))
    ? String(body.cadence)
    : "weekly";
  const category = String(body.category || "Video of the Week").trim();
  const isCashReward = Boolean(body.isCashReward);
  const totalPrizePoolMinorUnits = isCashReward
    ? Math.max(0, Math.round(Number(body.totalPrizePoolMinorUnits || (cadence === "monthly" ? 2100000 : 665000))))
    : 0;
  const fundedBudgetMinorUnits = isCashReward
    ? Math.max(0, Math.round(Number(body.fundedBudgetMinorUnits ?? 0)))
    : 0;
  const isFunded = !isCashReward || fundedBudgetMinorUnits >= totalPrizePoolMinorUnits;
  const monthKey = monthKeyNow();

  if (!title) {
    return jsonResponse({ error: "Competition title is required." }, 400);
  }

  const config = await ensureGlobalMonetizationConfig();
  const existingComps = await runQuery({ collectionId: "rewardCompetitions", limit: 60 }).catch(
    () => []
  );

  let committedThisMonth = 0;
  for (const c of existingComps) {
    if (
      c.id !== compId &&
      c.data.isCashReward === true &&
      String(c.data.monthKey || monthKey) === monthKey &&
      String(c.data.status || "") !== "paused"
    ) {
      committedThisMonth += Math.max(0, Number(c.data.totalPrizePoolMinorUnits || 0));
    }
  }

  let nextStatus = "draft";
  let autoPausedNote = "";
  if (body.publishNow) {
    if (isCashReward && !isFunded) {
      return jsonResponse(
        {
          error:
            "Cannot publish a cash competition before its full prize pool is funded or formally sponsored.",
        },
        400
      );
    }
    if (
      isCashReward &&
      committedThisMonth + totalPrizePoolMinorUnits > config.monthlyMaxRewardsBudgetMinorUnits
    ) {
      nextStatus = "paused";
      autoPausedNote =
        "Monthly maximum rewards budget cap exceeded; competition saved as paused until budget increases.";
    } else {
      nextStatus = "active";
    }
  }

  const durationDays = Math.max(1, Math.min(31, Number(body.durationDays || (cadence === "monthly" ? 30 : cadence === "weekly" ? 7 : 1))));
  const now = Date.now();
  const prizeBreakdown =
    cadence === "monthly" && isCashReward
      ? [1000000, 500000, 250000, 50000, 50000, 50000, 50000, 50000, 50000, 50000]
      : cadence === "weekly" && isCashReward
        ? [300000, 150000, 75000, 20000, 20000, 20000, 20000, 20000, 20000, 20000]
        : [];

  await setDoc(
    `rewardCompetitions/${compId}`,
    {
      compId,
      title,
      cadence,
      category,
      status: nextStatus,
      isCashReward,
      isFunded,
      fundedBudgetMinorUnits,
      totalPrizePoolMinorUnits,
      pointsReward: cadence === "daily" ? 15 : 50,
      monthKey,
      rulesSummary:
        String(body.rulesSummary || "").trim() ||
        "Original creator content only. Zero entry fees. Rewards depend on funded budget and safety checks.",
      scoringSummary:
        "40% judges score + 30% valid engagement + 20% consistency + 10% rate-limited audience vote.",
      tieBreakRule:
        String(body.tieBreakRule || "").trim() ||
        "Higher judges originality rating breaks ties.",
      prizeSummary: isCashReward
        ? `Total Funded Pool: KSh ${(totalPrizePoolMinorUnits / 100).toLocaleString("en-KE")}`
        : "Recognition badge & challenge points",
      prizeBreakdownMinorUnits: prizeBreakdown,
      startAt: new Date(now),
      endAt: new Date(now + durationDays * 24 * 3600 * 1000),
      createdAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    },
    { merge: true }
  );

  await writeAdminAuditLog({
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    actorRole: auth.ctx.role,
    actionType: nextStatus === "active" ? "publish_competition" : "save_competition",
    category: "rewards",
    targetCollection: "rewardCompetitions",
    targetId: compId,
    reason: autoPausedNote || `${nextStatus} ${cadence} competition '${title}'`,
    afterSummary: { status: nextStatus, totalPrizePoolMinorUnits, isFunded },
  });

  return jsonResponse({
    ok: true,
    compId,
    status: nextStatus,
    warning: autoPausedNote || null,
  });
}

export async function handleAdminScoreAndFinalizeAward(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.manage");
  if (auth.error || !auth.ctx) return auth.error!;

  const body = await readJsonBody<{
    competitionId?: string;
    entryId?: string;
    judgesScore?: number;
    flaggedAnomaly?: boolean;
    finalizeWinners?: boolean;
    reason?: string;
  }>(req);

  const compId = String(body.competitionId || "").trim();
  if (!compId) {
    return jsonResponse({ error: "competitionId is required." }, 400);
  }

  const compDoc = await getDoc(`rewardCompetitions/${compId}`);
  if (!compDoc.exists) {
    return jsonResponse({ error: "Competition not found." }, 404);
  }

  if (body.entryId) {
    const entryDoc = await getDoc(`rewardEntries/${body.entryId}`);
    if (!entryDoc.exists) {
      return jsonResponse({ error: "Entry not found." }, 404);
    }
    const nextJudges =
      typeof body.judgesScore === "number"
        ? Math.min(100, Math.max(0, body.judgesScore))
        : Number(entryDoc.data.judgesScore || 70);
    const nextFlag =
      typeof body.flaggedAnomaly === "boolean"
        ? body.flaggedAnomaly
        : Boolean(entryDoc.data.flaggedAnomaly);

    const nextTotal = computeWeightedScore({
      judgesScore: nextJudges,
      engagementScore: Number(entryDoc.data.engagementScore || 0),
      consistencyScore: Number(entryDoc.data.consistencyScore || 0),
      audienceVoteScore: Number(entryDoc.data.audienceVoteScore || 0),
    });

    await setDoc(
      `rewardEntries/${body.entryId}`,
      {
        judgesScore: nextJudges,
        flaggedAnomaly: nextFlag,
        totalScore: nextTotal,
        updatedAt: serverTimestamp(),
      },
      { merge: true }
    );
  }

  if (!body.finalizeWinners) {
    return jsonResponse({ ok: true, finalized: false });
  }

  if (String(compDoc.data.status || "") === "completed") {
    return jsonResponse({ error: "Competition winners have already been finalized." }, 409);
  }
  if (compDoc.data.isCashReward && !compDoc.data.isFunded) {
    return jsonResponse({ error: "Cannot pay winners from an unfunded competition." }, 400);
  }

  const entryDocs = await runQuery({
    collectionId: "rewardEntries",
    filters: [{ field: "competitionId", op: "EQUAL", value: compId }],
    limit: 100,
  });

  const eligibleEntries = entryDocs
    .filter((d) => d.data.flaggedAnomaly !== true)
    .sort((a, b) => Number(b.data.totalScore || 0) - Number(a.data.totalScore || 0));

  const breakdown = Array.isArray(compDoc.data.prizeBreakdownMinorUnits)
    ? compDoc.data.prizeBreakdownMinorUnits.map((n: unknown) => Math.max(0, Number(n || 0)))
    : [];

  let totalPaidMinor = 0;
  const writes: Array<{
    docPath: string;
    data: Record<string, unknown>;
    merge?: boolean;
  }> = [];

  for (let i = 0; i < eligibleEntries.length; i++) {
    const entry = eligibleEntries[i];
    const winnerUid = String(entry.data.creatorUid || "");
    const prizeMinor =
      compDoc.data.isCashReward && i < breakdown.length ? breakdown[i] : 0;

    writes.push({
      docPath: `rewardEntries/${entry.id}`,
      data: {
        rank: i + 1,
        prizeAwardedMinorUnits: prizeMinor,
        updatedAt: serverTimestamp(),
      },
      merge: true,
    });

    if (prizeMinor > 0 && winnerUid) {
      totalPaidMinor += prizeMinor;
      const [wDoc, mDoc] = await Promise.all([
        getDoc(`walletAccounts/${winnerUid}`),
        getDoc(`creatorMonetizationProfiles/${winnerUid}`),
      ]);
      const prevAvail = Math.max(0, Number(wDoc.data.availableMinorUnits || 0));
      const nextAvail = prevAvail + prizeMinor;
      const prevAwards = Math.max(0, Number(mDoc.data.awardEarningsMinorUnits || 0));
      const prevGifts = Math.max(0, Number(mDoc.data.giftEarningsMinorUnits || 0));
      const prevAds = Math.max(0, Number(mDoc.data.adRevenueEarningsMinorUnits || 0));

      const wLedgerId = newAutoId();
      const cLedgerId = newAutoId();

      writes.push(
        {
          docPath: `walletAccounts/${winnerUid}`,
          data: {
            uid: winnerUid,
            currency: "KES",
            availableMinorUnits: nextAvail,
            updatedAt: serverTimestamp(),
          },
          merge: true,
        },
        {
          docPath: `creatorMonetizationProfiles/${winnerUid}`,
          data: {
            uid: winnerUid,
            awardEarningsMinorUnits: prevAwards + prizeMinor,
            totalLifetimeEarningsMinorUnits: prevAwards + prizeMinor + prevGifts + prevAds,
            updatedAt: serverTimestamp(),
          },
          merge: true,
        },
        {
          docPath: `walletLedger/${wLedgerId}`,
          data: {
            entryId: wLedgerId,
            uid: winnerUid,
            transactionId: compId,
            entryType: "credit",
            amountMinorUnits: prizeMinor,
            balanceBeforeMinorUnits: prevAvail,
            balanceAfterMinorUnits: nextAvail,
            reference: compId,
            description: `Award #${i + 1} in ${String(compDoc.data.title || "VideoGram Award")}`,
            createdByUid: auth.ctx.uid,
            createdAt: serverTimestamp(),
          },
        },
        {
          docPath: `creatorEarningsLedger/${cLedgerId}`,
          data: {
            entryId: cLedgerId,
            uid: winnerUid,
            category: "award_prize",
            status: "confirmed",
            amountMinorUnits: prizeMinor,
            referenceId: compId,
            description: `Rank #${i + 1} prize (${String(compDoc.data.title || "")})`,
            createdAt: serverTimestamp(),
          },
        }
      );

      await dispatchUserNotification({
        recipientUid: winnerUid,
        eventId: `award_${compId}_${winnerUid}`,
        category: "creator_rewards",
        title: `VideoGram Award Winner (#${i + 1})!`,
        body: `You ranked #${i + 1} in ${String(compDoc.data.title || "")}. KSh ${(prizeMinor / 100).toFixed(2)} credited to your Creator Wallet.`,
        actorUid: auth.ctx.uid,
        actorName: auth.ctx.displayName,
        referenceId: compId,
        deepLink: "videogram://rewards",
      }).catch(() => undefined);
    }
  }

  writes.push({
    docPath: `rewardCompetitions/${compId}`,
    data: {
      status: "completed",
      totalPaidMinorUnits: totalPaidMinor,
      finalizedByUid: auth.ctx.uid,
      finalizedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
    },
    merge: true,
  });

  await commitWrites(writes);

  await writeAdminAuditLog({
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    actorRole: auth.ctx.role,
    actionType: "finalize_award_payouts",
    category: "rewards",
    targetCollection: "rewardCompetitions",
    targetId: compId,
    reason: String(body.reason || "Finalized competition rankings and released funded prizes"),
    afterSummary: { winnersCount: eligibleEntries.length, totalPaidMinor },
  });

  return jsonResponse({ ok: true, finalized: true, totalPaidMinor });
}

export async function handleAdminSettleAdRevenuePool(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.manage");
  if (auth.error || !auth.ctx) return auth.error!;

  const body = await readJsonBody<{
    periodLabel?: string;
    netAdRevenueKes?: number;
    netAdRevenueMinorUnits?: number;
    reason?: string;
  }>(req);

  const periodLabel = String(body.periodLabel || "").trim();
  const netAdRevenueMinorUnits =
    typeof body.netAdRevenueMinorUnits === "number" && body.netAdRevenueMinorUnits > 0
      ? Math.round(body.netAdRevenueMinorUnits)
      : Math.round(Number(body.netAdRevenueKes || 0) * 100);

  if (!periodLabel || netAdRevenueMinorUnits <= 0) {
    return jsonResponse(
      { error: "periodLabel and positive cleared net ad revenue are required." },
      400
    );
  }

  const config = await ensureGlobalMonetizationConfig();
  const creatorPoolMinorUnits = Math.floor((netAdRevenueMinorUnits * config.adCreatorPoolPct) / 100);
  const platformShareMinorUnits = netAdRevenueMinorUnits - creatorPoolMinorUnits;

  const approvedCreators = await runQuery({
    collectionId: "creatorMonetizationProfiles",
    filters: [{ field: "eligibilityStatus", op: "EQUAL", value: "approved" }],
    limit: 200,
  }).catch(() => []);

  const totalEligibleValidViews = approvedCreators.reduce(
    (sum, doc) => sum + Math.max(0, Number(doc.data.validViews30d || 0)),
    0
  );

  const cycleId = newAutoId();
  const writes: Array<{
    docPath: string;
    data: Record<string, unknown>;
    merge?: boolean;
  }> = [
    {
      docPath: `adRevenueCycles/${cycleId}`,
      data: {
        cycleId,
        periodLabel,
        netAdRevenueMinorUnits,
        creatorPoolMinorUnits,
        platformShareMinorUnits,
        creatorPoolPct: config.adCreatorPoolPct,
        platformSharePct: config.adPlatformSharePct,
        eligibleCreatorsCount: approvedCreators.length,
        totalEligibleValidViews,
        status: "settled",
        settledByUid: auth.ctx.uid,
        settledAt: serverTimestamp(),
      },
    },
    {
      docPath: `creatorEarningsLedger/${newAutoId()}`,
      data: {
        entryId: newAutoId(),
        uid: "platform",
        category: "ad_platform_share",
        status: "confirmed",
        amountMinorUnits: platformShareMinorUnits,
        referenceId: cycleId,
        description: `Ad revenue platform share (${config.adPlatformSharePct}%) for ${periodLabel}`,
        createdAt: serverTimestamp(),
      },
    },
  ];

  let distributedMinor = 0;
  if (totalEligibleValidViews > 0) {
    for (const c of approvedCreators) {
      const views = Math.max(0, Number(c.data.validViews30d || 0));
      if (views <= 0) continue;
      const payoutMinor = Math.floor((creatorPoolMinorUnits * views) / totalEligibleValidViews);
      if (payoutMinor <= 0) continue;
      distributedMinor += payoutMinor;

      const cUid = c.id;
      const wDoc = await getDoc(`walletAccounts/${cUid}`);
      const prevAvail = Math.max(0, Number(wDoc.data.availableMinorUnits || 0));
      const nextAvail = prevAvail + payoutMinor;
      const prevAds = Math.max(0, Number(c.data.adRevenueEarningsMinorUnits || 0));
      const prevGifts = Math.max(0, Number(c.data.giftEarningsMinorUnits || 0));
      const prevAwards = Math.max(0, Number(c.data.awardEarningsMinorUnits || 0));

      const wLedgerId = newAutoId();
      const cLedgerId = newAutoId();

      writes.push(
        {
          docPath: `walletAccounts/${cUid}`,
          data: {
            uid: cUid,
            currency: "KES",
            availableMinorUnits: nextAvail,
            updatedAt: serverTimestamp(),
          },
          merge: true,
        },
        {
          docPath: `creatorMonetizationProfiles/${cUid}`,
          data: {
            uid: cUid,
            adRevenueEarningsMinorUnits: prevAds + payoutMinor,
            totalLifetimeEarningsMinorUnits: prevAds + payoutMinor + prevGifts + prevAwards,
            updatedAt: serverTimestamp(),
          },
          merge: true,
        },
        {
          docPath: `walletLedger/${wLedgerId}`,
          data: {
            entryId: wLedgerId,
            uid: cUid,
            transactionId: cycleId,
            entryType: "credit",
            amountMinorUnits: payoutMinor,
            balanceBeforeMinorUnits: prevAvail,
            balanceAfterMinorUnits: nextAvail,
            reference: cycleId,
            description: `Ad revenue share (${periodLabel})`,
            createdByUid: auth.ctx.uid,
            createdAt: serverTimestamp(),
          },
        },
        {
          docPath: `creatorEarningsLedger/${cLedgerId}`,
          data: {
            entryId: cLedgerId,
            uid: cUid,
            category: "ad_revenue_credit",
            status: "confirmed",
            amountMinorUnits: payoutMinor,
            referenceId: cycleId,
            description: `${config.adCreatorPoolPct}% creator pool share (${periodLabel}, ${views} valid views)`,
            createdAt: serverTimestamp(),
          },
        }
      );

      await dispatchUserNotification({
        recipientUid: cUid,
        eventId: `ad_${cycleId}_${cUid}`,
        category: "creator_rewards",
        title: `Ad revenue settled (${periodLabel})`,
        body: `Your confirmed share of KSh ${(payoutMinor / 100).toFixed(2)} has been credited to your Creator Wallet.`,
        actorUid: auth.ctx.uid,
        actorName: auth.ctx.displayName,
        referenceId: cycleId,
        deepLink: "videogram://rewards",
      }).catch(() => undefined);
    }
  }

  await commitWrites(writes);
  await writeAdminAuditLog({
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    actorRole: auth.ctx.role,
    actionType: "settle_ad_revenue_pool",
    category: "rewards",
    targetCollection: "adRevenueCycles",
    targetId: cycleId,
    reason: String(body.reason || `Settled ${config.adCreatorPoolPct}/${config.adPlatformSharePct} ad pool for ${periodLabel}`),
    afterSummary: {
      netAdRevenueMinorUnits,
      creatorPoolMinorUnits,
      platformShareMinorUnits,
      distributedMinor,
    },
  });

  return jsonResponse({
    ok: true,
    cycleId,
    creatorPoolMinorUnits,
    platformShareMinorUnits,
    distributedMinor,
    eligibleCreatorsCount: approvedCreators.length,
  });
}

export async function handleAdminProcessWithdrawal(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.manage");
  if (auth.error || !auth.ctx) return auth.error!;

  const body = await readJsonBody<{
    withdrawalId?: string;
    nextStatus?: string;
    providerReference?: string;
    reason?: string;
  }>(req);

  const withdrawalId = String(body.withdrawalId || "").trim();
  const nextStatus = String(body.nextStatus || "").trim();
  const providerReference = String(body.providerReference || "").trim();
  const reason = String(body.reason || "").trim();

  if (
    !withdrawalId ||
    !["under_review", "processing", "paid", "rejected", "failed"].includes(nextStatus)
  ) {
    return jsonResponse({ error: "withdrawalId and valid nextStatus are required." }, 400);
  }
  if (nextStatus === "paid" && providerReference.length < 3) {
    return jsonResponse(
      { error: "Provide an M-Pesa transaction reference before marking a payout as Paid." },
      400
    );
  }

  const wdDoc = await getDoc(`withdrawalRequests/${withdrawalId}`);
  if (!wdDoc.exists) {
    return jsonResponse({ error: "Withdrawal request not found." }, 404);
  }

  const prevStatus = String(wdDoc.data.status || "requested");
  if (["paid", "rejected", "failed"].includes(prevStatus)) {
    return jsonResponse(
      { error: `Withdrawal is already finalized with status '${prevStatus}'.` },
      409
    );
  }

  const targetUid = String(wdDoc.data.uid || "");
  const [walletDoc, monDoc] = await Promise.all([
    getDoc(`walletAccounts/${targetUid}`),
    getDoc(`creatorMonetizationProfiles/${targetUid}`),
  ]);
  if ((nextStatus === "processing" || nextStatus === "paid") && monDoc.data.payoutVerified !== true) {
    return jsonResponse(
      { error: "Payout identity and M-Pesa account must be verified by finance before processing or payment." },
      409
    );
  }

  const grossMinorUnits = Math.max(0, Number(wdDoc.data.grossAmountMinorUnits || 0));
  const netPayoutMinorUnits = Math.max(0, Number(wdDoc.data.netPayoutMinorUnits || grossMinorUnits));

  const prevHeld = Math.max(0, Number(monDoc.data.heldWithdrawalMinorUnits || 0));
  const writes: Array<{
    docPath: string;
    data: Record<string, unknown>;
    merge?: boolean;
  }> = [
    {
      docPath: `withdrawalRequests/${withdrawalId}`,
      data: {
        status: nextStatus,
        providerReference: providerReference || String(wdDoc.data.providerReference || ""),
        statusReason: reason || `Updated to ${nextStatus} by ${auth.ctx.displayName}`,
        reviewedByUid: auth.ctx.uid,
        updatedAt: serverTimestamp(),
      },
      merge: true,
    },
  ];

  if (nextStatus === "paid") {
    const prevWithdrawn = Math.max(0, Number(walletDoc.data.totalWithdrawnMinorUnits || 0));
    writes.push(
      {
        docPath: `creatorMonetizationProfiles/${targetUid}`,
        data: {
          heldWithdrawalMinorUnits: Math.max(0, prevHeld - grossMinorUnits),
          updatedAt: serverTimestamp(),
        },
        merge: true,
      },
      {
        docPath: `walletAccounts/${targetUid}`,
        data: {
          totalWithdrawnMinorUnits: prevWithdrawn + grossMinorUnits,
          updatedAt: serverTimestamp(),
        },
        merge: true,
      }
    );
  } else if (nextStatus === "rejected" || nextStatus === "failed") {
    // Atomic reconciliation back to creator available balance
    const prevAvail = Math.max(0, Number(walletDoc.data.availableMinorUnits || 0));
    const nextAvail = prevAvail + grossMinorUnits;
    const wLedgerId = newAutoId();
    const cLedgerId = newAutoId();

    writes.push(
      {
        docPath: `walletAccounts/${targetUid}`,
        data: {
          availableMinorUnits: nextAvail,
          updatedAt: serverTimestamp(),
        },
        merge: true,
      },
      {
        docPath: `creatorMonetizationProfiles/${targetUid}`,
        data: {
          heldWithdrawalMinorUnits: Math.max(0, prevHeld - grossMinorUnits),
          updatedAt: serverTimestamp(),
        },
        merge: true,
      },
      {
        docPath: `walletLedger/${wLedgerId}`,
        data: {
          entryId: wLedgerId,
          uid: targetUid,
          transactionId: withdrawalId,
          entryType: "reversal",
          amountMinorUnits: grossMinorUnits,
          balanceBeforeMinorUnits: prevAvail,
          balanceAfterMinorUnits: nextAvail,
          reference: withdrawalId,
          description: `Withdrawal ${nextStatus}: funds returned to available balance`,
          createdByUid: auth.ctx.uid,
          createdAt: serverTimestamp(),
        },
      },
      {
        docPath: `creatorEarningsLedger/${cLedgerId}`,
        data: {
          entryId: cLedgerId,
          uid: targetUid,
          category: "withdrawal_release",
          status: "reversed",
          amountMinorUnits: grossMinorUnits,
          referenceId: withdrawalId,
          description: `Returned KSh ${(grossMinorUnits / 100).toFixed(2)} after withdrawal ${nextStatus}`,
          createdAt: serverTimestamp(),
        },
      }
    );
  }

  await commitWrites(writes);
  await writeAdminAuditLog({
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    actorRole: auth.ctx.role,
    actionType: `withdrawal_${nextStatus}`,
    category: "rewards",
    targetCollection: "withdrawalRequests",
    targetId: withdrawalId,
    targetUid,
    reason: reason || `Processed withdrawal status '${nextStatus}'`,
    afterSummary: { status: nextStatus, providerReference },
  });

  await dispatchUserNotification({
    recipientUid: targetUid,
    eventId: `wd_${withdrawalId}_${nextStatus}`,
    category: "withdrawal",
    title: `M-Pesa withdrawal ${nextStatus.replace("_", " ")}`,
    body:
      nextStatus === "paid"
        ? `KSh ${(netPayoutMinorUnits / 100).toFixed(2)} sent to ${String(wdDoc.data.msisdnMasked || "")}. Ref: ${providerReference}.`
        : nextStatus === "rejected" || nextStatus === "failed"
          ? `Your withdrawal was ${nextStatus}. KSh ${(grossMinorUnits / 100).toFixed(2)} has been returned to your available balance.`
          : `Withdrawal status updated to ${nextStatus.replace("_", " ")}.`,
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    referenceId: withdrawalId,
    deepLink: "videogram://withdrawals",
  }).catch(() => undefined);

  return jsonResponse({ ok: true, withdrawalId, status: nextStatus });
}

export async function handleAdminExportMonetizationReport(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "finance.export");
  if (auth.error || !auth.ctx) return auth.error!;

  const [ledgerDocs, wdDocs] = await Promise.all([
    runQuery({
      collectionId: "creatorEarningsLedger",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 200,
    }).catch(() => []),
    runQuery({
      collectionId: "withdrawalRequests",
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 100,
    }).catch(() => []),
  ]);

  const lines: string[] = [
    "Section,RecordId,Uid,CategoryOrStatus,AmountKES,Reference,Details",
  ];
  for (const d of ledgerDocs) {
    const amt = (Number(d.data.amountMinorUnits || 0) / 100).toFixed(2);
    const desc = String(d.data.description || "").replaceAll(",", " ");
    lines.push(
      `Ledger,${d.id},${String(d.data.uid || "")},${String(d.data.category || "")},${amt},${String(d.data.referenceId || "")},${desc}`
    );
  }
  for (const w of wdDocs) {
    const amt = (Number(w.data.netPayoutMinorUnits || 0) / 100).toFixed(2);
    lines.push(
      `Withdrawal,${w.id},${String(w.data.uid || "")},${String(w.data.status || "")},${amt},${String(w.data.providerReference || "")},${String(w.data.msisdnMasked || "")}`
    );
  }

  return jsonResponse({
    ok: true,
    csv: lines.join("\n"),
    rowCount: lines.length - 1,
  });
}

export async function handleAdminVerifyCreatorPayoutIdentity(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "rewards.manage");
  if (auth.error || !auth.ctx) return auth.error!;

  const body = await readJsonBody<{
    uid?: string;
    verified?: boolean;
    identityChecked?: boolean;
    phoneOwnershipChecked?: boolean;
    reason?: string;
  }>(req);
  const uid = String(body.uid || "").trim();
  const reason = String(body.reason || "").trim();
  if (!uid || typeof body.verified !== "boolean" || reason.length < 8) {
    return jsonResponse({ error: "uid, verified and a review reason of at least 8 characters are required." }, 400);
  }
  if (body.verified && (body.identityChecked !== true || body.phoneOwnershipChecked !== true)) {
    return jsonResponse({ error: "Confirm both legal identity and M-Pesa phone ownership checks before verification." }, 400);
  }

  const profile = await getDoc(`creatorMonetizationProfiles/${uid}`);
  if (!profile.exists) return jsonResponse({ error: "Creator monetization profile not found." }, 404);
  if (body.verified && (
    String(profile.data.payoutFullName || "").trim().length < 3 ||
    String(profile.data.payoutMsisdnMasked || "").trim().length < 5
  )) {
    return jsonResponse({ error: "Creator must submit payout name and M-Pesa details before finance can verify them." }, 409);
  }

  await setDoc(`creatorMonetizationProfiles/${uid}`, {
    payoutVerified: body.verified,
    payoutIdentityReviewReason: reason.slice(0, 500),
    payoutIdentityReviewedByUid: auth.ctx.uid,
    payoutIdentityReviewedAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  }, { merge: true });

  await writeAdminAuditLog({
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    actorRole: auth.ctx.role,
    actionType: body.verified ? "creator_payout_identity_verified" : "creator_payout_identity_rejected",
    category: "rewards",
    targetCollection: "creatorMonetizationProfiles",
    targetId: uid,
    targetUid: uid,
    reason,
    afterSummary: { payoutVerified: body.verified },
  });

  await dispatchUserNotification({
    recipientUid: uid,
    eventId: `payout_identity_${uid}_${body.verified ? "verified" : "not_verified"}_${Date.now()}`,
    category: "payment",
    title: body.verified ? "Payout details verified" : "Payout verification needs attention",
    body: body.verified
      ? "Finance has verified your identity and M-Pesa payout account."
      : "Finance could not verify your payout details. Review the reason and update your details.",
    actorUid: auth.ctx.uid,
    actorName: auth.ctx.displayName,
    deepLink: "videogram://wallet",
  }).catch(() => undefined);

  return jsonResponse({ ok: true, uid, payoutVerified: body.verified });
}
