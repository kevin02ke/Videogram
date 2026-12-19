import {
  commitWrites,
  dispatchUserNotification,
  getDoc,
  getServiceRoleHeaders,
  getSupabaseUrl,
  isSupabaseConfigured,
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

// =========================================================================
// AUTOMATED M-PESA STK PAYMENT GATEWAY ADAPTER (SERVER-ONLY CREDENTIALS)
// =========================================================================

const GATEWAY_API_BASE_URL = "https://backend.payhero.co.ke/api/v2";

function timingSafeEquals(a: string, b: string): boolean {
  const bytesA = new TextEncoder().encode(a);
  const bytesB = new TextEncoder().encode(b);
  if (bytesA.length !== bytesB.length) return false;
  let diff = 0;
  for (let i = 0; i < bytesA.length; i++) {
    diff |= bytesA[i] ^ bytesB[i];
  }
  return diff === 0;
}

function resolveAutomaticCallbackUrl(req: Request): string {
  const explicit = (Deno.env.get("MPESA_CALLBACK_URL") || "").trim();
  const supaUrl = (Deno.env.get("SUPABASE_URL") || "").trim().replace(/\/+$/, "");
  const reqOrigin = (() => {
    try {
      return new URL(req.url).origin;
    } catch {
      return "";
    }
  })();

  const baseOrigin = supaUrl.startsWith("https://") ? supaUrl : reqOrigin;
  const baseCallback = explicit.startsWith("https://")
    ? explicit
    : `${baseOrigin}/functions/v1/videogram-api/mpesaPaymentCallback`;

  const secret = (Deno.env.get("MPESA_WEBHOOK_SECRET") || "").trim();
  if (!secret) return baseCallback;
  const separator = baseCallback.includes("?") ? "&" : "?";
  return `${baseCallback}${separator}token=${encodeURIComponent(secret)}`;
}

function resolveBasicAuthHeader(): string | null {
  const rawToken = (Deno.env.get("MPESA_BASIC_AUTH_TOKEN") || "")
    .trim()
    .replace(/^["']|["']$/g, "")
    .trim();
  if (rawToken) {
    if (/^basic\s+/i.test(rawToken)) {
      return `Basic ${rawToken.replace(/^basic\s+/i, "").trim()}`;
    }
    return `Basic ${rawToken}`;
  }
  const username = (Deno.env.get("MPESA_API_USERNAME") || "").trim();
  const password = (Deno.env.get("MPESA_API_PASSWORD") || "").trim();
  if (username && password) {
    return `Basic ${btoa(`${username}:${password}`)}`;
  }
  return null;
}

function resolveChannelId(): number | null {
  const raw = (Deno.env.get("MPESA_CHANNEL_ID") || "")
    .trim()
    .replace(/^["']|["']$/g, "")
    .trim();
  if (!raw) return null;
  const parsed = Number(raw);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : null;
}

export function missingGatewayCredentials(): string[] {
  const missing: string[] = [];
  if (!resolveBasicAuthHeader()) {
    missing.push("MPESA_BASIC_AUTH_TOKEN (or MPESA_API_USERNAME + MPESA_API_PASSWORD)");
  }
  if (!resolveChannelId()) {
    missing.push("MPESA_CHANNEL_ID");
  }
  return missing;
}

export function isGatewayConfigured(): boolean {
  return missingGatewayCredentials().length === 0;
}

export function isWalletPaymentsEnabled(configWalletEnabled?: unknown): boolean {
  const envFlag = (Deno.env.get("WALLET_PAYMENTS_ENABLED") || "").trim().toLowerCase();
  if (envFlag === "false" || configWalletEnabled === false) return false;
  if (envFlag === "true" || configWalletEnabled === true) return true;
  return isGatewayConfigured();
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

async function initiateStkCollection(input: {
  amountKes: number;
  msisdn: string;
  accountReference: string;
  customerName: string;
  callbackUrl: string;
}): Promise<{
  merchantRequestId: string;
  checkoutRequestId: string;
  externalReference: string;
  gatewayReference: string;
  customerMessage: string;
}> {
  const authHeader = resolveBasicAuthHeader();
  const channelId = resolveChannelId();
  if (!authHeader || !channelId) {
    throw new Error(
      `M-Pesa gateway is not configured on server. Missing: ${missingGatewayCredentials().join(", ")}`
    );
  }

  const resp = await fetch(`${GATEWAY_API_BASE_URL}/payments`, {
    method: "POST",
    headers: {
      Authorization: authHeader,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      amount: Math.round(input.amountKes),
      phone_number: input.msisdn,
      channel_id: channelId,
      provider: "m-pesa",
      external_reference: input.accountReference,
      customer_name: input.customerName.slice(0, 60) || "VideoGram User",
      callback_url: input.callbackUrl,
    }),
  });

  const data = (await resp.json().catch(() => ({}))) as {
    success?: boolean;
    reference?: string;
    CheckoutRequestID?: string;
    checkout_request_id?: string;
    MerchantRequestID?: string;
    merchant_request_id?: string;
    message?: string;
    error?: string;
  };

  if (!resp.ok || data.success === false) {
    throw new Error(
      data.message || data.error || `M-Pesa STK initiation failed (HTTP ${resp.status}).`
    );
  }

  const checkoutId =
    data.CheckoutRequestID ||
    data.checkout_request_id ||
    data.reference ||
    input.accountReference;

  return {
    merchantRequestId: data.MerchantRequestID || data.merchant_request_id || "",
    checkoutRequestId: checkoutId,
    externalReference: input.accountReference,
    gatewayReference: data.reference || input.accountReference,
    customerMessage: "M-Pesa prompt sent to your phone. Enter your PIN to confirm.",
  };
}

async function queryGatewayTransactionStatus(reference: string): Promise<{
  state: "pending" | "completed" | "failed";
  resultCode?: number;
  resultDesc?: string;
  receiptNumber?: string;
  amountKes?: number;
}> {
  const authHeader = resolveBasicAuthHeader();
  if (!authHeader) {
    throw new Error("M-Pesa gateway credentials are not configured.");
  }

  const url = `${GATEWAY_API_BASE_URL}/transaction-status?reference=${encodeURIComponent(reference)}`;
  const resp = await fetch(url, {
    method: "GET",
    headers: {
      Authorization: authHeader,
      "Content-Type": "application/json",
    },
  });

  const data = (await resp.json().catch(() => ({}))) as {
    status?: string;
    payment_reference?: string;
    third_party_reference?: string;
    provider_reference?: string;
    MpesaReceiptNumber?: string;
    amount?: number;
    message?: string;
    ResultDesc?: string;
    ResultCode?: number;
  };

  if (!resp.ok) {
    return {
      state: "pending",
      resultDesc: data.message || `Status check HTTP ${resp.status}`,
    };
  }

  const rawStatus = (data.status || "").trim().toUpperCase();
  const receipt =
    data.third_party_reference ||
    data.MpesaReceiptNumber ||
    data.provider_reference ||
    data.payment_reference ||
    undefined;

  if (rawStatus === "SUCCESS" || rawStatus === "COMPLETED") {
    return {
      state: "completed",
      resultCode: 0,
      resultDesc: data.ResultDesc || data.message || "Payment verified.",
      receiptNumber: receipt,
      amountKes: typeof data.amount === "number" ? data.amount : undefined,
    };
  }

  if (rawStatus === "FAILED" || rawStatus === "CANCELLED" || rawStatus === "CANCELED") {
    return {
      state: "failed",
      resultCode: typeof data.ResultCode === "number" ? data.ResultCode : 1,
      resultDesc: data.ResultDesc || data.message || "Payment failed or was cancelled.",
    };
  }

  return {
    state: "pending",
    resultDesc: data.ResultDesc || data.message || "Awaiting customer PIN confirmation.",
  };
}

// =========================================================================
// ATOMIC IDEMPOTENT DEPOSIT FINALIZATION
// =========================================================================

async function finalizeDepositOutcome(params: {
  txDoc: SupabaseDoc;
  outcome: "completed" | "failed" | "timed_out";
  receiptNumber?: string | null;
  resultCode?: number;
  resultDesc?: string;
  merchantRequestId?: string | null;
  source: "webhook" | "auto_verify" | "scheduled_reconciler";
}): Promise<{ alreadyProcessed: boolean; status: string; uid: string; amountMinorUnits: number }> {
  const { txDoc, outcome, receiptNumber, resultCode, resultDesc, merchantRequestId, source } = params;
  const txId = txDoc.id;

  for (let attempt = 0; attempt < 3; attempt++) {
    const freshTx = attempt === 0 ? txDoc : await getDoc(`financialTransactions/${txId}`);
    if (!freshTx.exists) throw new Error("TX_NOT_FOUND");

    const txData = freshTx.data;
    const uid = String(txData.uid || "");
    const amountMinorUnits = Number(txData.amountMinorUnits || 0);
    const currentStatus = String(txData.status || "pending");

    if (currentStatus === "completed" || currentStatus === "failed" || currentStatus === "refunded") {
      return { alreadyProcessed: true, status: currentStatus, uid, amountMinorUnits };
    }

    const walletDoc = await getDoc(`walletAccounts/${uid}`);
    const prevAvail = Number(walletDoc.data.availableMinorUnits || 0);
    const prevPending = Number(walletDoc.data.pendingMinorUnits || 0);
    const prevDeposited = Number(walletDoc.data.totalDepositedMinorUnits || 0);
    const nextPending = Math.max(0, prevPending - amountMinorUnits);

    const refKey = String(txData.externalReference || txData.reference || txId);
    const cbPath = `paymentCallbacks/mpesa_${txId}`;

    try {
      if (outcome === "completed") {
        const idemKey = `dep_credit_${txId}`;
        const idemPath = `walletIdempotencyKeys/${idemKey}`;
        const ledgerId = newAutoId();
        const effectiveReceipt = receiptNumber || String(txData.reference || txId);
        const nextAvail = prevAvail + amountMinorUnits;

        await commitWrites([
          {
            docPath: idemPath,
            data: {
              key: idemKey,
              uid,
              transactionId: txId,
              createdAt: serverTimestamp(),
            },
            precondition: { exists: false },
          },
          {
            docPath: `walletAccounts/${uid}`,
            data: {
              uid,
              currency: "KES",
              availableMinorUnits: nextAvail,
              pendingMinorUnits: nextPending,
              status: String(walletDoc.data.status || "active"),
              totalDepositedMinorUnits: prevDeposited + amountMinorUnits,
              updatedAt: serverTimestamp(),
            },
            merge: true,
            precondition: walletDoc.exists
              ? { updateTime: walletDoc.updateTime }
              : { exists: false },
          },
          {
            docPath: `walletLedger/${ledgerId}`,
            data: {
              entryId: ledgerId,
              uid,
              transactionId: txId,
              entryType: "credit",
              amountMinorUnits,
              balanceBeforeMinorUnits: prevAvail,
              balanceAfterMinorUnits: nextAvail,
              idempotencyKey: idemKey,
              reference: effectiveReceipt,
              description: "M-Pesa STK deposit verified",
              createdByUid: `system:${source}`,
              createdAt: serverTimestamp(),
            },
            precondition: { exists: false },
          },
          {
            docPath: `financialTransactions/${txId}`,
            data: {
              status: "completed",
              providerReference: effectiveReceipt,
              completedAt: serverTimestamp(),
              updatedAt: serverTimestamp(),
            },
            merge: true,
            precondition: { updateTime: freshTx.updateTime },
          },
          {
            docPath: cbPath,
            data: {
              callbackId: `mpesa_${txId}`,
              provider: "mpesa_gateway",
              externalReference: refKey,
              checkoutRequestId: txData.checkoutRequestId || null,
              merchantRequestId: merchantRequestId || txData.merchantRequestId || null,
              resultCode: typeof resultCode === "number" ? resultCode : 0,
              resultDesc: resultDesc || "Payment verified.",
              providerReference: effectiveReceipt,
              matchedTransactionId: txId,
              uid,
              source,
              processingStatus: "processed",
              receivedAt: serverTimestamp(),
            },
            merge: true,
          },
        ]);

        await dispatchUserNotification({
          recipientUid: uid,
          eventId: `pay_${txId}_completed`,
          category: "payment",
          title: "Deposit Confirmed",
          body: `KES ${(amountMinorUnits / 100).toFixed(2)} credited to your VideoGram Wallet${receiptNumber ? ` (${receiptNumber})` : ""}.`,
          actorUid: "system",
          actorName: "VideoGram Wallet",
          referenceId: txId,
          deepLink: "videogram://wallet",
        }).catch(() => undefined);

        return { alreadyProcessed: false, status: "completed", uid, amountMinorUnits };
      }

      const failWrites = [
        ...(walletDoc.exists
          ? [
              {
                docPath: `walletAccounts/${uid}`,
                data: {
                  pendingMinorUnits: nextPending,
                  updatedAt: serverTimestamp(),
                },
                merge: true,
                precondition: { updateTime: walletDoc.updateTime },
              },
            ]
          : []),
        {
          docPath: `financialTransactions/${txId}`,
          data: {
            status: outcome,
            failureReason: (resultDesc || "Payment was not completed.").slice(0, 300),
            updatedAt: serverTimestamp(),
          },
          merge: true,
          precondition: { updateTime: freshTx.updateTime },
        },
        {
          docPath: cbPath,
          data: {
            callbackId: `mpesa_${txId}`,
            provider: "mpesa_gateway",
            externalReference: refKey,
            checkoutRequestId: txData.checkoutRequestId || null,
            merchantRequestId: merchantRequestId || txData.merchantRequestId || null,
            resultCode: typeof resultCode === "number" ? resultCode : 1,
            resultDesc: resultDesc || (outcome === "timed_out" ? "Timed out" : "Failed"),
            matchedTransactionId: txId,
            uid,
            source,
            processingStatus: "processed",
            receivedAt: serverTimestamp(),
          },
          merge: true,
        },
      ];

      await commitWrites(failWrites);

      await dispatchUserNotification({
        recipientUid: uid,
        eventId: `pay_${txId}_${outcome}`,
        category: "payment",
        title: "Deposit Not Completed",
        body: `M-Pesa deposit was not completed: ${resultDesc || "Cancelled or timed out"}.`,
        actorUid: "system",
        actorName: "VideoGram Wallet",
        referenceId: txId,
        deepLink: "videogram://wallet",
      }).catch(() => undefined);

      return { alreadyProcessed: false, status: outcome, uid, amountMinorUnits };
    } catch (err) {
      if (err instanceof SupabaseConflictError && attempt < 2) {
        continue;
      }
      if (err instanceof SupabaseConflictError) {
        const after = await getDoc(`financialTransactions/${txId}`);
        return {
          alreadyProcessed: true,
          status: String(after.data.status || currentStatus),
          uid,
          amountMinorUnits,
        };
      }
      throw err;
    }
  }

  throw new Error("Unable to finalize deposit outcome after retries.");
}

async function verifyAndFinalizePendingTransaction(
  txDoc: SupabaseDoc,
  source: "auto_verify" | "scheduled_reconciler"
): Promise<{ status: string; providerReference: string | null }> {
  const currentStatus = String(txDoc.data.status || "pending");
  if (currentStatus !== "pending") {
    return {
      status: currentStatus,
      providerReference:
        typeof txDoc.data.providerReference === "string"
          ? txDoc.data.providerReference
          : null,
    };
  }

  const createdMs = txDoc.timestamps.createdAt ?? Date.now();
  const ageMs = Date.now() - createdMs;
  const queryRefs = Array.from(new Set([
    txDoc.data.gatewayReference,
    txDoc.data.externalReference,
    txDoc.data.reference,
    txDoc.data.checkoutRequestId,
  ].map((value) => String(value || "").trim()).filter(Boolean)));

  if (queryRefs.length > 0 && isGatewayConfigured()) {
    let queryResult: Awaited<ReturnType<typeof queryGatewayTransactionStatus>> = {
      state: "pending", resultDesc: "No provider status response yet.",
    };
    for (const queryRef of queryRefs) {
      const candidate = await queryGatewayTransactionStatus(queryRef);
      queryResult = candidate;
      if (candidate.state !== "pending" ||
          !String(candidate.resultDesc || "").startsWith("Status check HTTP")) {
        break;
      }
    }

    if (queryResult.state === "completed") {
      const expectedKes = Math.round(Number(txDoc.data.amountMinorUnits || 0) / 100);
      if (
        typeof queryResult.amountKes === "number" &&
        queryResult.amountKes > 0 &&
        Math.round(queryResult.amountKes) !== expectedKes
      ) {
        await finalizeDepositOutcome({
          txDoc,
          outcome: "failed",
          resultCode: 1,
          resultDesc: "Verified payment amount did not match requested deposit amount.",
          source,
        });
        return { status: "failed", providerReference: null };
      }

      await finalizeDepositOutcome({
        txDoc,
        outcome: "completed",
        receiptNumber: queryResult.receiptNumber || null,
        resultCode: 0,
        resultDesc: queryResult.resultDesc || "Payment verified automatically.",
        source,
      });
      return {
        status: "completed",
        providerReference: queryResult.receiptNumber || null,
      };
    }

    if (
      queryResult.state === "failed" ||
      (queryResult.state === "pending" && ageMs > 15 * 60 * 1000 &&
        !String(queryResult.resultDesc || "").startsWith("Status check HTTP"))
    ) {
      const nextStatus = queryResult.state === "failed" ? "failed" : "timed_out";
      await finalizeDepositOutcome({
        txDoc,
        outcome: nextStatus,
        resultCode: queryResult.resultCode ?? 1,
        resultDesc:
          queryResult.resultDesc || "Timed out awaiting M-Pesa confirmation.",
        source,
      });
      return { status: nextStatus, providerReference: null };
    }
  } else if (ageMs > 15 * 60 * 1000) {
    await finalizeDepositOutcome({
      txDoc,
      outcome: "timed_out",
      resultCode: 1,
      resultDesc: "Payment timed out after 15 minutes without confirmation.",
      source,
    });
    return { status: "timed_out", providerReference: null };
  }

  return { status: "pending", providerReference: null };
}

// =========================================================================
// ROUTE HANDLERS
// =========================================================================

export async function handleGetWalletOverview(req: Request): Promise<Response> {
  if (!isSupabaseConfigured()) {
    return jsonResponse(
      {
        code: "SERVER_NOT_CONFIGURED",
        error:
          "SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are not configured in Supabase Edge Function Secrets yet.",
        missingConfiguration: ["SUPABASE_URL", "SUPABASE_SERVICE_ROLE_KEY"],
      },
      503
    );
  }

  const auth = await verifyAuthenticatedContext(req);
  if (auth.error || !auth.ctx) return auth.error!;
  const uid = auth.ctx.uid;

  const [walletDoc, txDocs, ledgerDocs, refundDocs, configDoc] = await Promise.all([
    getDoc(`walletAccounts/${uid}`),
    runQuery({
      collectionId: "financialTransactions",
      filters: [{ field: "uid", op: "EQUAL", value: uid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 50,
    }),
    runQuery({
      collectionId: "walletLedger",
      filters: [{ field: "uid", op: "EQUAL", value: uid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 60,
    }),
    runQuery({
      collectionId: "refundRequests",
      filters: [{ field: "uid", op: "EQUAL", value: uid }],
      orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
      limit: 20,
    }),
    getDoc("platformConfig/global"),
  ]);

  const features = (configDoc.data.features || {}) as Record<string, unknown>;
  const walletEnabledFlag = isWalletPaymentsEnabled(features.walletEnabled);
  const missingKeys = missingGatewayCredentials();

  const wallet = walletDoc.exists
    ? {
        ...walletDoc.data,
        updatedAtMillis: walletDoc.timestamps.updatedAt ?? null,
      }
    : {
        uid,
        currency: "KES",
        availableMinorUnits: 0,
        pendingMinorUnits: 0,
        heldEscrowMinorUnits: 0,
        status: walletEnabledFlag ? "active" : "disabled",
        totalDepositedMinorUnits: 0,
        totalWithdrawnMinorUnits: 0,
        totalRefundedMinorUnits: 0,
        updatedAtMillis: null,
      };

  return jsonResponse({
    wallet,
    transactions: txDocs.map((d) => ({
      ...d.data,
      transactionId: d.data.transactionId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
      updatedAtMillis: d.timestamps.updatedAt ?? null,
      completedAtMillis: d.timestamps.completedAt ?? null,
    })),
    ledger: ledgerDocs.map((d) => ({
      ...d.data,
      entryId: d.data.entryId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    refunds: refundDocs.map((d) => ({
      ...d.data,
      refundId: d.data.refundId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
      updatedAtMillis: d.timestamps.updatedAt ?? null,
    })),
    providers: [
      {
        providerId: "mpesa_gateway",
        displayName: "M-Pesa STK",
        currency: "KES",
        configured: isGatewayConfigured(),
        walletEnabled: walletEnabledFlag,
        environment: "live",
        missingRequirements: [
          ...(!walletEnabledFlag && isGatewayConfigured()
            ? ["Wallet payments disabled by admin"]
            : []),
          ...missingKeys,
        ],
      },
    ],
  });
}

export async function handleInitiateWalletDeposit(req: Request): Promise<Response> {
  const auth = await verifyAuthenticatedContext(req);
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    amountKes?: number;
    phoneNumber?: string;
    idempotencyKey?: string;
  }>(req);

  const amountKes = Number(body.amountKes || 0);
  const msisdn = normalizeKenyaMsisdn(String(body.phoneNumber || ""));
  const idempotencyKey = String(body.idempotencyKey || "").trim();

  if (!Number.isInteger(amountKes) || amountKes < 9 || amountKes > 150000) {
    return jsonResponse(
      { error: "Amount must be a whole KES integer between KES 9 and KES 150,000." },
      400
    );
  }
  if (!msisdn) {
    return jsonResponse(
      {
        error:
          "Enter a valid Kenyan mobile money number (e.g., 0712345678 or 254712345678).",
      },
      400
    );
  }
  if (idempotencyKey.length < 8 || idempotencyKey.length > 100) {
    return jsonResponse({ error: "Valid idempotencyKey is required." }, 400);
  }

  const [settingsDoc, walletDoc, configDoc] = await Promise.all([
    getDoc(`users/${ctx.uid}/private/settings`),
    getDoc(`walletAccounts/${ctx.uid}`),
    getDoc("platformConfig/global"),
  ]);

  const birthYear = Number(settingsDoc.data.birthYear || 0);
  const currentYear = new Date().getUTCFullYear();
  // A birth year alone cannot prove an exact 18th birthday. Fail closed when
  // missing/invalid, and require a year that guarantees the account is 18+.
  if (
    !Number.isInteger(birthYear) ||
    birthYear < 1900 ||
    birthYear > currentYear ||
    currentYear - birthYear < 19
  ) {
    return jsonResponse(
      { error: "Wallet deposits require verified adult age eligibility." },
      403
    );
  }
  if (walletDoc.exists && walletDoc.data.status === "frozen") {
    return jsonResponse(
      { error: "Your wallet is currently frozen. Contact support." },
      403
    );
  }

  const features = (configDoc.data.features || {}) as Record<string, unknown>;
  const walletEnabledFlag = isWalletPaymentsEnabled(features.walletEnabled);
  if (!walletEnabledFlag || !isGatewayConfigured()) {
    const missing = [
      ...(!walletEnabledFlag && isGatewayConfigured()
        ? ["WALLET_PAYMENTS_ENABLED"]
        : []),
      ...missingGatewayCredentials(),
    ];
    return jsonResponse(
      {
        code: "PROVIDER_NOT_CONFIGURED",
        error: `M-Pesa payment gateway requires server API credentials. Missing: ${missing.join(", ")}`,
        missingConfiguration: missing,
      },
      503
    );
  }

  const idemId = `dep_${ctx.uid}_${idempotencyKey.replace(/[^a-zA-Z0-9_-]/g, "_")}`;
  const existingIdem = await getDoc(`walletIdempotencyKeys/${idemId}`);
  if (existingIdem.exists) {
    const existingTxId = String(existingIdem.data.transactionId || "");
    const existingTx = existingTxId
      ? await getDoc(`financialTransactions/${existingTxId}`)
      : null;
    return jsonResponse({
      idempotentReplay: true,
      transactionId: existingTxId,
      transaction: existingTx?.exists ? existingTx.data : null,
      customerMessage: "M-Pesa prompt already initiated. Verifying automatically...",
    });
  }

  const txId = newAutoId();
  const externalReference = `DEP-${txId.slice(0, 10).toUpperCase()}`;
  const amountMinorUnits = amountKes * 100;

  let gatewayResp;
  try {
    gatewayResp = await initiateStkCollection({
      amountKes,
      msisdn,
      accountReference: externalReference,
      customerName: ctx.displayName || "VideoGram User",
      callbackUrl: resolveAutomaticCallbackUrl(req),
    });
  } catch (err) {
    return jsonResponse(
      {
        error:
          err instanceof Error
            ? err.message
            : "Failed to initiate M-Pesa payment prompt.",
      },
      502
    );
  }

  for (let attempt = 0; attempt < 2; attempt++) {
    const latestWallet = attempt === 0 ? walletDoc : await getDoc(`walletAccounts/${ctx.uid}`);
    const prevPending = Number(latestWallet.data.pendingMinorUnits || 0);
    try {
      await commitWrites([
        {
          docPath: `walletIdempotencyKeys/${idemId}`,
          data: {
            key: idemId,
            uid: ctx.uid,
            transactionId: txId,
            createdAt: serverTimestamp(),
          },
          precondition: { exists: false },
        },
        latestWallet.exists
          ? {
              docPath: `walletAccounts/${ctx.uid}`,
              data: {
                pendingMinorUnits: prevPending + amountMinorUnits,
                updatedAt: serverTimestamp(),
              },
              merge: true,
              precondition: { updateTime: latestWallet.updateTime },
            }
          : {
              docPath: `walletAccounts/${ctx.uid}`,
              data: {
                uid: ctx.uid,
                currency: "KES",
                availableMinorUnits: 0,
                pendingMinorUnits: amountMinorUnits,
                heldEscrowMinorUnits: 0,
                status: "active",
                totalDepositedMinorUnits: 0,
                totalWithdrawnMinorUnits: 0,
                totalRefundedMinorUnits: 0,
                createdAt: serverTimestamp(),
                updatedAt: serverTimestamp(),
              },
              precondition: { exists: false },
            },
        {
          docPath: `financialTransactions/${txId}`,
          data: {
            transactionId: txId,
            uid: ctx.uid,
            type: "deposit",
            direction: "credit",
            amountMinorUnits,
            currency: "KES",
            status: "pending",
            provider: "mpesa_gateway",
            providerReference: null,
            externalReference, // Merchant reference sent to PayHero.
            gatewayReference: gatewayResp.gatewayReference, // Provider-side reference for PayHero status lookups.
            merchantRequestId: gatewayResp.merchantRequestId,
            checkoutRequestId: gatewayResp.checkoutRequestId,
            phoneNumberMasked: maskMsisdn(msisdn),
            idempotencyKey,
            reference: externalReference,
            failureReason: null,
            createdAt: serverTimestamp(),
            updatedAt: serverTimestamp(),
            completedAt: null,
          },
          precondition: { exists: false },
        },
      ]);
      break;
    } catch (err) {
      if (err instanceof SupabaseConflictError && attempt === 0) {
        const retryIdem = await getDoc(`walletIdempotencyKeys/${idemId}`);
        if (retryIdem.exists) {
          return jsonResponse({
            idempotentReplay: true,
            transactionId: String(retryIdem.data.transactionId || txId),
            customerMessage: "M-Pesa prompt sent. Verifying automatically...",
            status: "pending",
          });
        }
        continue;
      }
      throw err;
    }
  }

  return jsonResponse({
    ok: true,
    transactionId: txId,
    checkoutRequestId: gatewayResp.checkoutRequestId,
    reference: externalReference,
    customerMessage: gatewayResp.customerMessage,
    status: "pending",
  });
}

export async function handleMpesaGatewayCallback(req: Request): Promise<Response> {
  if (req.method !== "POST") {
    return jsonResponse({ error: "Method Not Allowed" }, 405);
  }

  const url = new URL(req.url);
  const expectedSecret = (Deno.env.get("MPESA_WEBHOOK_SECRET") || "").trim();
  const providedSecret =
    req.headers.get("x-webhook-secret") || url.searchParams.get("token") || "";

  // Fail closed: never accept payment callbacks until a shared secret is configured.
  if (!expectedSecret) {
    return jsonResponse(
      { ResultCode: 1, ResultDesc: "Payment callback authentication is not configured." },
      503
    );
  }
  if (!providedSecret || !timingSafeEquals(expectedSecret, providedSecret)) {
    return jsonResponse(
      { ResultCode: 1, ResultDesc: "Unauthorized webhook callback" },
      401
    );
  }

  const payload = await readJsonBody<{
    status?: boolean;
    response?: {
      Amount?: number;
      amount?: number;
      CheckoutRequestID?: string;
      checkout_request_id?: string;
      ExternalReference?: string;
      User_Reference?: string;
      Transaction_Reference?: string;
      reference?: string;
      payment_reference?: string;
      MerchantRequestID?: string;
      merchant_request_id?: string;
      MPESA_Reference?: string;
      MpesaReceiptNumber?: string;
      third_party_reference?: string;
      ResultCode?: number;
      ResultDesc?: string;
      Status?: string;
      message?: string;
      woocommerce_payment_status?: string;
    };
  }>(req);

  const raw = payload.response;
  if (!raw) {
    return jsonResponse({ ResultCode: 1, ResultDesc: "Invalid callback structure" }, 400);
  }
  const rawStatus = String(raw.Status || raw.woocommerce_payment_status || "").trim().toLowerCase();
  const providerReference = String(raw.Transaction_Reference || raw.reference || raw.payment_reference || "").trim();
  const resp = {
    Amount: typeof raw.Amount === "number" ? raw.Amount : typeof raw.amount === "number" ? raw.amount : undefined,
    CheckoutRequestID: raw.CheckoutRequestID || raw.checkout_request_id,
    ExternalReference: raw.User_Reference || raw.ExternalReference,
    MerchantRequestID: raw.MerchantRequestID || raw.merchant_request_id,
    MpesaReceiptNumber: raw.MPESA_Reference || raw.MpesaReceiptNumber || raw.third_party_reference,
    ResultCode: typeof raw.ResultCode === "number" ? raw.ResultCode
      : payload.status === true || ["success","completed","paid"].includes(rawStatus) ? 0 : 1,
    ResultDesc: raw.ResultDesc || raw.message || raw.Transaction_Reference || raw.woocommerce_payment_status || "",
    Status: payload.status === true ? "success" : raw.Status || raw.woocommerce_payment_status || "failed",
    TransactionReference: providerReference,
  };

  if (!resp.ExternalReference && !resp.CheckoutRequestID && !resp.TransactionReference) {
    return jsonResponse({ ResultCode: 1, ResultDesc: "Invalid callback structure" }, 400);
  }

  const externalRef = String(resp.ExternalReference || "").trim();
  const checkoutId = String(resp.CheckoutRequestID || "").trim();
  const gatewayRef = String(resp.TransactionReference || "").trim();

  let txDocs = externalRef
    ? await runQuery({
        collectionId: "financialTransactions",
        filters: [{ field: "externalReference", op: "EQUAL", value: externalRef }],
        limit: 1,
      })
    : [];

  if (txDocs.length === 0 && gatewayRef) {
    txDocs = await runQuery({
      collectionId: "financialTransactions",
      filters: [{ field: "gatewayReference", op: "EQUAL", value: gatewayRef }],
      limit: 1,
    });
  }

  if (txDocs.length === 0 && checkoutId) {
    txDocs = await runQuery({
      collectionId: "financialTransactions",
      filters: [{ field: "checkoutRequestId", op: "EQUAL", value: checkoutId }],
      limit: 1,
    });
  }

  if (txDocs.length === 0) {
    const unmatchedId = `unmatched_${externalRef || checkoutId}`;
    await setDoc(
      `paymentCallbacks/${unmatchedId}`,
      {
        callbackId: unmatchedId,
        provider: "mpesa_gateway",
        externalReference: externalRef || null,
        checkoutRequestId: checkoutId || null,
        resultCode: typeof resp.ResultCode === "number" ? resp.ResultCode : -1,
        resultDesc: resp.ResultDesc || resp.Status || "",
        matchedTransactionId: null,
        processingStatus: "unmatched",
        receivedAt: serverTimestamp(),
      },
      { merge: true }
    );
    return jsonResponse({ ResultCode: 0, ResultDesc: "Accepted" });
  }

  const txDoc = txDocs[0];
  const callbackStatus = String(resp.Status || "").toLowerCase();
  const isSuccess =
    ["success", "completed", "paid"].includes(callbackStatus) && resp.ResultCode === 0;

  if (isSuccess) {
    const verifyRef =
      gatewayRef || String(txDoc.data.gatewayReference || "") ||
      externalRef || String(txDoc.data.externalReference || "") || checkoutId;
    if (isGatewayConfigured() && verifyRef) {
      const serverCheck = await queryGatewayTransactionStatus(verifyRef);
      if (serverCheck.state === "failed") {
        await finalizeDepositOutcome({
          txDoc,
          outcome: "failed",
          resultCode: serverCheck.resultCode ?? 1,
          resultDesc: serverCheck.resultDesc || "Gateway verification reported failed.",
          merchantRequestId: resp.MerchantRequestID || null,
          source: "webhook",
        });
        return jsonResponse({ ResultCode: 0, ResultDesc: "Processed" });
      }
      if (serverCheck.state !== "completed") {
        return jsonResponse({ ResultCode: 0, ResultDesc: "Awaiting final confirmation" });
      }
      const expectedKes = Math.round(Number(txDoc.data.amountMinorUnits || 0) / 100);
      if (
        typeof serverCheck.amountKes === "number" &&
        serverCheck.amountKes > 0 &&
        Math.round(serverCheck.amountKes) !== expectedKes
      ) {
        await finalizeDepositOutcome({
          txDoc,
          outcome: "failed",
          resultCode: 1,
          resultDesc: "Payment amount mismatch detected during verification.",
          merchantRequestId: resp.MerchantRequestID || null,
          source: "webhook",
        });
        return jsonResponse({ ResultCode: 0, ResultDesc: "Processed" });
      }
      await finalizeDepositOutcome({
        txDoc,
        outcome: "completed",
        receiptNumber: resp.MpesaReceiptNumber || serverCheck.receiptNumber || null,
        resultCode: 0,
        resultDesc: resp.ResultDesc || serverCheck.resultDesc || "Success",
        merchantRequestId: resp.MerchantRequestID || null,
        source: "webhook",
      });
      return jsonResponse({ ResultCode: 0, ResultDesc: "Callback verified and processed" });
    }
  }

  if (!isSuccess) {
    await finalizeDepositOutcome({
      txDoc,
      outcome: "failed",
      resultCode: typeof resp.ResultCode === "number" ? resp.ResultCode : 1,
      resultDesc: resp.ResultDesc || resp.Status || "Payment cancelled or failed.",
      merchantRequestId: resp.MerchantRequestID || null,
      source: "webhook",
    });
  }

  return jsonResponse({ ResultCode: 0, ResultDesc: "Callback processed" });
}

export async function handleVerifyTransactionStatus(req: Request): Promise<Response> {
  const auth = await verifyAuthenticatedContext(req);
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{ transactionId?: string }>(req);
  const transactionId = String(body.transactionId || "").trim();
  if (!transactionId) {
    return jsonResponse({ error: "Missing transactionId" }, 400);
  }

  const txDoc = await getDoc(`financialTransactions/${transactionId}`);
  if (!txDoc.exists) {
    return jsonResponse({ error: "Transaction not found." }, 404);
  }
  const isFinance = ctx.role === "finance_admin" || ctx.role === "super_admin";
  if (txDoc.data.uid !== ctx.uid && !isFinance) {
    return jsonResponse({ error: "Permission denied." }, 403);
  }

  const verified = await verifyAndFinalizePendingTransaction(txDoc, "auto_verify");
  return jsonResponse({
    transactionId,
    status: verified.status,
    providerReference: verified.providerReference,
  });
}

export async function handleReconcilePendingPayments(req: Request): Promise<Response> {
  if (!isGatewayConfigured()) {
    return jsonResponse({ checked: 0, message: "Gateway credentials not configured." });
  }

  // Allow either authenticated finance staff OR optional cron secret
  const cronSecret = (Deno.env.get("MPESA_WEBHOOK_SECRET") || "").trim();
  const providedSecret = req.headers.get("x-webhook-secret") || "";
  if (!(cronSecret && providedSecret && timingSafeEquals(cronSecret, providedSecret))) {
    const auth = await requireStaffPermission(req, "finance.reconcile");
    if (auth.error) return auth.error;
  }

  const pendingDocs = await runQuery({
    collectionId: "financialTransactions",
    filters: [{ field: "status", op: "EQUAL", value: "pending" }],
    limit: 30,
  });

  const cutoffMs = Date.now() - 25 * 1000;
  let checked = 0;
  for (const doc of pendingDocs) {
    if (doc.data.type !== "deposit") continue;
    const createdMs = doc.timestamps.createdAt ?? Date.now();
    if (createdMs > cutoffMs) continue;
    checked += 1;
    await verifyAndFinalizePendingTransaction(doc, "scheduled_reconciler").catch(
      () => undefined
    );
  }
  return jsonResponse({ ok: true, checked });
}

export async function handleRequestWalletRefund(req: Request): Promise<Response> {
  const auth = await verifyAuthenticatedContext(req);
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{ transactionId?: string; reason?: string }>(req);
  const transactionId = String(body.transactionId || "").trim();
  const reason = String(body.reason || "").trim();
  if (!transactionId || reason.length < 6) {
    return jsonResponse(
      { error: "transactionId and reason (>= 6 chars) are required." },
      400
    );
  }

  const txDoc = await getDoc(`financialTransactions/${transactionId}`);
  if (!txDoc.exists) {
    return jsonResponse({ error: "Original transaction not found." }, 404);
  }
  const orig = txDoc.data;
  if (orig.uid !== ctx.uid) {
    return jsonResponse(
      { error: "You can only request refunds on your own transactions." },
      403
    );
  }
  if (orig.status !== "completed" || orig.type === "refund") {
    return jsonResponse(
      { error: "Only completed non-refund transactions are eligible for refund." },
      400
    );
  }

  const existing = await runQuery({
    collectionId: "refundRequests",
    filters: [{ field: "originalTransactionId", op: "EQUAL", value: transactionId }],
    limit: 1,
  });
  if (existing.length > 0) {
    return jsonResponse(
      { error: "A refund request already exists for this transaction." },
      409
    );
  }

  const refundId = newAutoId();
  await setDoc(`refundRequests/${refundId}`, {
    refundId,
    uid: ctx.uid,
    requesterName: ctx.displayName,
    originalTransactionId: transactionId,
    amountMinorUnits: Number(orig.amountMinorUnits || 0),
    currency: String(orig.currency || "KES"),
    reason: reason.slice(0, 500),
    status: "requested",
    reviewedByUid: null,
    reviewedByName: null,
    decisionNote: null,
    refundTransactionId: null,
    createdAt: serverTimestamp(),
    updatedAt: serverTimestamp(),
  });

  return jsonResponse({ ok: true, refundId, status: "requested" });
}

export async function handleAdminGetFinanceOverview(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "finance.view");
  if (auth.error) return auth.error;

  const [txDocs, refundDocs, cbDocs, walletDocs, reportDocs, configDoc] =
    await Promise.all([
      runQuery({
        collectionId: "financialTransactions",
        orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
        limit: 100,
      }),
      runQuery({
        collectionId: "refundRequests",
        orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
        limit: 50,
      }),
      runQuery({
        collectionId: "paymentCallbacks",
        orderBy: [{ field: "receivedAt", direction: "DESCENDING" }],
        limit: 40,
      }),
      runQuery({ collectionId: "walletAccounts", limit: 200 }),
      runQuery({
        collectionId: "financialReports",
        orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
        limit: 20,
      }),
      getDoc("platformConfig/global"),
    ]);

  let totalAvailableMinorUnits = 0;
  let totalPendingMinorUnits = 0;
  let totalDepositedMinorUnits = 0;
  let totalRefundedMinorUnits = 0;
  for (const w of walletDocs) {
    totalAvailableMinorUnits += Number(w.data.availableMinorUnits || 0);
    totalPendingMinorUnits += Number(w.data.pendingMinorUnits || 0);
    totalDepositedMinorUnits += Number(w.data.totalDepositedMinorUnits || 0);
    totalRefundedMinorUnits += Number(w.data.totalRefundedMinorUnits || 0);
  }

  const features = (configDoc.data.features || {}) as Record<string, unknown>;
  const walletEnabledFlag = isWalletPaymentsEnabled(features.walletEnabled);

  return jsonResponse({
    summary: {
      currency: "KES",
      walletCount: walletDocs.length,
      totalAvailableMinorUnits,
      totalPendingMinorUnits,
      totalDepositedMinorUnits,
      totalRefundedMinorUnits,
      gatewayConfigured: isGatewayConfigured(),
      missingGatewayKeys: missingGatewayCredentials(),
      walletEnabled: walletEnabledFlag,
    },
    transactions: txDocs.map((d) => ({
      ...d.data,
      transactionId: d.data.transactionId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
      completedAtMillis: d.timestamps.completedAt ?? null,
    })),
    refunds: refundDocs.map((d) => ({
      ...d.data,
      refundId: d.data.refundId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
    callbacks: cbDocs.map((d) => ({
      ...d.data,
      callbackId: d.data.callbackId || d.id,
      receivedAtMillis: d.timestamps.receivedAt ?? null,
    })),
    reports: reportDocs.map((d) => ({
      ...d.data,
      reportId: d.data.reportId || d.id,
      createdAtMillis: d.timestamps.createdAt ?? null,
    })),
  });
}

export async function handleAdminProcessRefundDecision(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "finance.refund");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    refundId?: string;
    decision?: "approve" | "reject";
    note?: string;
  }>(req);
  const refundId = String(body.refundId || "").trim();
  const decision = body.decision;
  const note = String(body.note || "").trim();

  if (!refundId || (decision !== "approve" && decision !== "reject") || note.length < 4) {
    return jsonResponse(
      {
        error: "refundId, decision ('approve' | 'reject'), and note (>= 4 chars) are required.",
      },
      400
    );
  }

  const refundDoc = await getDoc(`refundRequests/${refundId}`);
  if (!refundDoc.exists) {
    return jsonResponse({ error: "Refund request not found." }, 404);
  }
  const r = refundDoc.data;
  if (r.status !== "requested" && r.status !== "under_review") {
    return jsonResponse({ error: "Refund request has already been processed." }, 409);
  }

  const uid = String(r.uid || "");
  const origTxId = String(r.originalTransactionId || "");
  const amountMinorUnits = Number(r.amountMinorUnits || 0);
  let resultStatus = "rejected";
  let refundTxId: string | null = null;

  if (decision === "reject") {
    await commitWrites([
      {
        docPath: `refundRequests/${refundId}`,
        data: {
          status: "rejected",
          reviewedByUid: ctx.uid,
          reviewedByName: ctx.displayName,
          decisionNote: note.slice(0, 400),
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: { updateTime: refundDoc.updateTime },
      },
    ]);
  } else {
    const idemKey = `refund_${refundId}`;
    const walletDoc = await getDoc(`walletAccounts/${uid}`);
    const prevAvail = Number(walletDoc.data.availableMinorUnits || 0);
    const prevRefunded = Number(walletDoc.data.totalRefundedMinorUnits || 0);
    const nextAvail = prevAvail + amountMinorUnits;
    refundTxId = newAutoId();
    const ledgerId = newAutoId();
    const refCode = `RFD-${refundId.slice(0, 8).toUpperCase()}`;

    await commitWrites([
      {
        docPath: `walletIdempotencyKeys/${idemKey}`,
        data: {
          key: idemKey,
          uid,
          transactionId: refundTxId,
          createdAt: serverTimestamp(),
        },
        precondition: { exists: false },
      },
      {
        docPath: `walletAccounts/${uid}`,
        data: {
          uid,
          currency: "KES",
          availableMinorUnits: nextAvail,
          status: String(walletDoc.data.status || "active"),
          totalRefundedMinorUnits: prevRefunded + amountMinorUnits,
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: walletDoc.exists
          ? { updateTime: walletDoc.updateTime }
          : { exists: false },
      },
      {
        docPath: `financialTransactions/${refundTxId}`,
        data: {
          transactionId: refundTxId,
          uid,
          type: "refund",
          direction: "credit",
          amountMinorUnits,
          currency: "KES",
          status: "completed",
          provider: "wallet_internal",
          providerReference: refCode,
          relatedEntityId: origTxId,
          idempotencyKey: idemKey,
          reference: refCode,
          createdAt: serverTimestamp(),
          updatedAt: serverTimestamp(),
          completedAt: serverTimestamp(),
        },
        precondition: { exists: false },
      },
      {
        docPath: `walletLedger/${ledgerId}`,
        data: {
          entryId: ledgerId,
          uid,
          transactionId: refundTxId,
          entryType: "refund",
          amountMinorUnits,
          balanceBeforeMinorUnits: prevAvail,
          balanceAfterMinorUnits: nextAvail,
          idempotencyKey: idemKey,
          reference: refCode,
          description: `Approved refund for transaction ${origTxId}`,
          createdByUid: ctx.uid,
          createdAt: serverTimestamp(),
        },
        precondition: { exists: false },
      },
      {
        docPath: `financialTransactions/${origTxId}`,
        data: {
          status: "refunded",
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: { exists: true },
      },
      {
        docPath: `refundRequests/${refundId}`,
        data: {
          status: "processed",
          reviewedByUid: ctx.uid,
          reviewedByName: ctx.displayName,
          decisionNote: note.slice(0, 400),
          refundTransactionId: refundTxId,
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: { updateTime: refundDoc.updateTime },
      },
    ]);
    resultStatus = "processed";
  }

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: `REFUND_${decision.toUpperCase()}`,
    category: "finance",
    targetCollection: "refundRequests",
    targetId: refundId,
    targetUid: uid,
    reason: note,
    afterSummary: { status: resultStatus, refundTransactionId: refundTxId, amountMinorUnits },
  });

  await dispatchUserNotification({
    recipientUid: uid,
    eventId: `refund_${refundId}_${resultStatus}`,
    category: "refund",
    title: resultStatus === "processed" ? "Refund Credited" : "Refund Request Declined",
    body:
      resultStatus === "processed"
        ? `KES ${(amountMinorUnits / 100).toFixed(2)} has been refunded to your VideoGram Wallet.`
        : `Refund declined: ${note.slice(0, 180)}`,
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    referenceId: refundId,
    deepLink: "videogram://wallet",
  }).catch(() => undefined);

  return jsonResponse({
    ok: true,
    uid,
    status: resultStatus,
    amountMinorUnits,
    refundTxId,
    auditLogId: auditId,
  });
}

export async function handleAdminReconcilePayment(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "finance.reconcile");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const body = await readJsonBody<{
    transactionId?: string;
    outcome?: "completed" | "failed";
    providerReference?: string;
    reason?: string;
  }>(req);

  const transactionId = String(body.transactionId || "").trim();
  const outcome = body.outcome;
  const providerRef = String(body.providerReference || "").trim();
  const reason = String(body.reason || "").trim();

  if (!transactionId || (outcome !== "completed" && outcome !== "failed") || reason.length < 5) {
    return jsonResponse(
      {
        error:
          "transactionId, outcome ('completed' | 'failed'), and audit reason (>= 5 chars) are required.",
      },
      400
    );
  }
  if (outcome === "completed" && providerRef.length < 4) {
    return jsonResponse(
      {
        error:
          "Verified M-Pesa receipt/reference is required to manually mark a transaction completed.",
      },
      400
    );
  }

  const txDoc = await getDoc(`financialTransactions/${transactionId}`);
  if (!txDoc.exists) {
    return jsonResponse({ error: "Transaction not found." }, 404);
  }
  const d = txDoc.data;
  if (d.status !== "pending" && d.status !== "timed_out") {
    return jsonResponse(
      { error: "Only pending or timed_out transactions can be manually reconciled." },
      400
    );
  }

  const uid = String(d.uid || "");
  const amountMinorUnits = Number(d.amountMinorUnits || 0);
  const walletDoc = await getDoc(`walletAccounts/${uid}`);
  const prevAvail = Number(walletDoc.data.availableMinorUnits || 0);
  const prevPending = Number(walletDoc.data.pendingMinorUnits || 0);
  const idemKey = `rec_${transactionId}`;

  if (outcome === "completed") {
    const nextAvail = prevAvail + amountMinorUnits;
    const ledgerId = newAutoId();
    await commitWrites([
      {
        docPath: `walletIdempotencyKeys/${idemKey}`,
        data: { key: idemKey, uid, transactionId, createdAt: serverTimestamp() },
        precondition: { exists: false },
      },
      {
        docPath: `walletAccounts/${uid}`,
        data: {
          uid,
          currency: "KES",
          availableMinorUnits: nextAvail,
          pendingMinorUnits: Math.max(0, prevPending - amountMinorUnits),
          status: String(walletDoc.data.status || "active"),
          totalDepositedMinorUnits:
            Number(walletDoc.data.totalDepositedMinorUnits || 0) + amountMinorUnits,
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: walletDoc.exists
          ? { updateTime: walletDoc.updateTime }
          : { exists: false },
      },
      {
        docPath: `walletLedger/${ledgerId}`,
        data: {
          entryId: ledgerId,
          uid,
          transactionId,
          entryType: "credit",
          amountMinorUnits,
          balanceBeforeMinorUnits: prevAvail,
          balanceAfterMinorUnits: nextAvail,
          idempotencyKey: idemKey,
          reference: providerRef,
          description: `Admin reconciliation: ${reason.slice(0, 120)}`,
          createdByUid: ctx.uid,
          createdAt: serverTimestamp(),
        },
        precondition: { exists: false },
      },
      {
        docPath: `financialTransactions/${transactionId}`,
        data: {
          status: "completed",
          providerReference: providerRef,
          completedAt: serverTimestamp(),
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: { updateTime: txDoc.updateTime },
      },
    ]);
  } else {
    await commitWrites([
      {
        docPath: `walletIdempotencyKeys/${idemKey}`,
        data: { key: idemKey, uid, transactionId, createdAt: serverTimestamp() },
        precondition: { exists: false },
      },
      ...(walletDoc.exists
        ? [
            {
              docPath: `walletAccounts/${uid}`,
              data: {
                pendingMinorUnits: Math.max(0, prevPending - amountMinorUnits),
                updatedAt: serverTimestamp(),
              },
              merge: true,
              precondition: { updateTime: walletDoc.updateTime },
            },
          ]
        : []),
      {
        docPath: `financialTransactions/${transactionId}`,
        data: {
          status: "failed",
          failureReason: reason.slice(0, 300),
          updatedAt: serverTimestamp(),
        },
        merge: true,
        precondition: { updateTime: txDoc.updateTime },
      },
    ]);
  }

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: `FINANCE_RECONCILE_${outcome.toUpperCase()}`,
    category: "finance",
    targetCollection: "financialTransactions",
    targetId: transactionId,
    targetUid: uid,
    reason,
    afterSummary: { outcome, providerReference: providerRef || null },
  });

  await dispatchUserNotification({
    recipientUid: uid,
    eventId: `reconcile_${transactionId}_${outcome}`,
    category: "wallet",
    title: outcome === "completed" ? "Payment Reconciled & Credited" : "Payment Marked Failed",
    body: reason.slice(0, 180),
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    referenceId: transactionId,
    deepLink: "videogram://wallet",
  }).catch(() => undefined);

  return jsonResponse({ ok: true, transactionId, outcome, auditLogId: auditId });
}

export async function handleAdminExportFinancialReport(req: Request): Promise<Response> {
  const auth = await requireStaffPermission(req, "finance.export");
  if (auth.error || !auth.ctx) return auth.error!;
  const ctx = auth.ctx;

  const docs = await runQuery({
    collectionId: "financialTransactions",
    orderBy: [{ field: "createdAt", direction: "DESCENDING" }],
    limit: 200,
  });

  let completedTotalMinor = 0;
  let pendingTotalMinor = 0;
  let refundedTotalMinor = 0;
  const csvLines = [
    "transactionId,uid,type,direction,amountKES,status,provider,providerReference,reference",
  ];

  for (const d of docs) {
    const t = d.data;
    const amt = Number(t.amountMinorUnits || 0);
    if (t.status === "completed") completedTotalMinor += amt;
    if (t.status === "pending") pendingTotalMinor += amt;
    if (t.status === "refunded" || t.type === "refund") refundedTotalMinor += amt;
    csvLines.push(
      [
        d.id,
        t.uid || "",
        t.type || "",
        t.direction || "",
        (amt / 100).toFixed(2),
        t.status || "",
        t.provider || "",
        t.providerReference || "",
        t.reference || "",
      ].join(",")
    );
  }

  const reportId = newAutoId();
  await setDoc(`financialReports/${reportId}`, {
    reportId,
    generatedByUid: ctx.uid,
    generatedByName: ctx.displayName,
    currency: "KES",
    transactionCount: docs.length,
    completedTotalMinorUnits: completedTotalMinor,
    pendingTotalMinorUnits: pendingTotalMinor,
    refundedTotalMinorUnits: refundedTotalMinor,
    createdAt: serverTimestamp(),
  });

  const auditId = await writeAdminAuditLog({
    actorUid: ctx.uid,
    actorName: ctx.displayName,
    actorRole: ctx.role,
    actionType: "FINANCIAL_REPORT_EXPORTED",
    category: "finance",
    targetCollection: "financialReports",
    targetId: reportId,
    reason: `Generated KES financial report (${docs.length} records)`,
  });

  return jsonResponse({
    ok: true,
    reportId,
    auditLogId: auditId,
    summary: {
      currency: "KES",
      transactionCount: docs.length,
      completedTotalMinorUnits: completedTotalMinor,
      pendingTotalMinorUnits: pendingTotalMinor,
      refundedTotalMinorUnits: refundedTotalMinor,
    },
    csvContent: csvLines.join("\n"),
  });
}

function escrowUuid(value: unknown, label: string): string {
  const id = String(value || "").trim();
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)) {
    throw new Error(`${label} must be a valid account or order ID.`);
  }
  return id;
}

async function escrowRpc(name: string, args: Record<string, unknown>): Promise<unknown> {
  const base = getSupabaseUrl();
  if (!base) throw new Error("Supabase is not configured.");
  const response = await fetch(`${base}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: getServiceRoleHeaders(),
    body: JSON.stringify(args),
  });
  const data = await response.json().catch(() => null);
  if (!response.ok) {
    const message = typeof data?.message === "string" ? data.message
      : typeof data?.details === "string" ? data.details
      : `Escrow request failed (${response.status}).`;
    throw new Error(message);
  }
  return data;
}

export async function handleGetEscrowOrders(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const uid = escrowUuid(verified.ctx.uid, "Account ID");
  const base = getSupabaseUrl();
  const qs = new URLSearchParams({
    select: "id,buyer_uid,seller_uid,title,description,amount_minor_units,currency,status,created_at,released_at,refunded_at,disputed_at,buyer:profiles!escrow_orders_buyer_uid_fkey(username,full_name),seller:profiles!escrow_orders_seller_uid_fkey(username,full_name),escrow_events!escrow_events_escrow_id_fkey(id,actor_uid,event_type,note,created_at)",
    or: `(buyer_uid.eq.${uid},seller_uid.eq.${uid})`,
    order: "created_at.desc",
    limit: "50",
  });
  const response = await fetch(`${base}/rest/v1/escrow_orders?${qs.toString()}`, {
    method: "GET", headers: getServiceRoleHeaders(),
  });
  const rows = await response.json().catch(() => []);
  if (!response.ok) {
    const message = typeof rows?.message === "string" ? rows.message : "Could not load escrow orders.";
    return jsonResponse({ error: message }, response.status);
  }
  return jsonResponse({ orders: rows });
}

export async function handleCreateEscrowOrder(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const body = await readJsonBody<{
    sellerUid?: string; amountKes?: number; title?: string; description?: string; idempotencyKey?: string;
  }>(req);
  const sellerUid = escrowUuid(body.sellerUid, "Seller ID");
  const amountKes = Number(body.amountKes);
  const title = String(body.title || "").trim();
  const description = String(body.description || "").trim();
  const idempotencyKey = String(body.idempotencyKey || "").trim();
  if (!Number.isSafeInteger(amountKes) || amountKes < 1 || amountKes > 5000000) {
    return jsonResponse({ error: "Enter an amount between KES 1 and KES 5,000,000." }, 400);
  }
  if (title.length < 3 || title.length > 140 || description.length > 5000) {
    return jsonResponse({ error: "Please provide a valid escrow title and description." }, 400);
  }
  if (idempotencyKey.length < 8 || idempotencyKey.length > 128) {
    return jsonResponse({ error: "A transaction key is required. Please retry." }, 400);
  }
  const id = await escrowRpc("videogram_create_escrow_order", {
    p_buyer_uid: verified.ctx.uid,
    p_seller_uid: sellerUid,
    p_amount_minor_units: amountKes * 100,
    p_title: title,
    p_description: description,
    p_idempotency_key: idempotencyKey,
  });
  return jsonResponse({ ok: true, id: String(id), status: "funded", amountKes });
}

export async function handleReleaseEscrowOrder(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const body = await readJsonBody<{ escrowId?: string }>(req);
  const escrowId = escrowUuid(body.escrowId, "Escrow ID");
  const result = await escrowRpc("videogram_release_escrow_order", {
    p_escrow_id: escrowId, p_actor_uid: verified.ctx.uid,
  });
  return jsonResponse({ ok: true, result });
}

export async function handleRefundEscrowOrder(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const body = await readJsonBody<{ escrowId?: string }>(req);
  const escrowId = escrowUuid(body.escrowId, "Escrow ID");
  const result = await escrowRpc("videogram_refund_escrow_order", {
    p_escrow_id: escrowId, p_actor_uid: verified.ctx.uid,
  });
  return jsonResponse({ ok: true, result });
}

export async function handleDisputeEscrowOrder(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const body = await readJsonBody<{ escrowId?: string; note?: string }>(req);
  const escrowId = escrowUuid(body.escrowId, "Escrow ID");
  const note = String(body.note || "").trim().slice(0, 2000);
  const result = await escrowRpc("videogram_dispute_escrow_order", {
    p_escrow_id: escrowId, p_actor_uid: verified.ctx.uid, p_note: note,
  });
  return jsonResponse({ ok: true, result });
}

export async function handleAdminResolveEscrowOrder(req: Request): Promise<Response> {
  const verified = await requireStaffPermission(req, "finance.reconcile");
  if (verified.error || !verified.ctx) return verified.error!;
  const body = await readJsonBody<{ escrowId?: string; resolution?: string; note?: string }>(req);
  const escrowId = escrowUuid(body.escrowId, "Escrow ID");
  const resolution = String(body.resolution || "").trim().toLowerCase();
  if (resolution !== "release" && resolution !== "refund") {
    return jsonResponse({ error: "Resolution must be release or refund." }, 400);
  }
  const result = await escrowRpc("videogram_admin_resolve_escrow_order", {
    p_escrow_id: escrowId, p_admin_uid: verified.ctx.uid, p_resolution: resolution,
    p_note: String(body.note || "").trim().slice(0, 2000),
  });
  return jsonResponse({ ok: true, result });
}

export async function handleAdminGetDisputedEscrowOrders(req: Request): Promise<Response> {
  const verified = await requireStaffPermission(req, "finance.reconcile");
  if (verified.error || !verified.ctx) return verified.error!;
  const base = getSupabaseUrl();
  const qs = new URLSearchParams({
    select: "id,buyer_uid,seller_uid,title,description,amount_minor_units,currency,status,created_at,disputed_at,buyer:profiles!escrow_orders_buyer_uid_fkey(username,full_name),seller:profiles!escrow_orders_seller_uid_fkey(username,full_name),escrow_events!escrow_events_escrow_id_fkey(id,actor_uid,event_type,note,created_at)",
    status: "eq.disputed",
    order: "disputed_at.asc",
    limit: "100",
  });
  const response = await fetch(`${base}/rest/v1/escrow_orders?${qs.toString()}`, {
    method: "GET", headers: getServiceRoleHeaders(),
  });
  const rows = await response.json().catch(() => []);
  if (!response.ok) {
    const message = typeof rows?.message === "string" ? rows.message : "Could not load disputed escrow orders.";
    return jsonResponse({ error: message }, response.status);
  }
  return jsonResponse({ orders: rows });
}

export async function handleAcceptEscrowOrder(req: Request): Promise<Response> {
  const verified = await verifyAuthenticatedContext(req);
  if (verified.error || !verified.ctx) return verified.error!;
  const body = await readJsonBody<{ escrowId?: string }>(req);
  const escrowId = escrowUuid(body.escrowId, "Escrow ID");
  const result = await escrowRpc("videogram_accept_escrow_order", {
    p_escrow_id: escrowId, p_actor_uid: verified.ctx.uid,
  });
  return jsonResponse({ ok: true, result });
}
