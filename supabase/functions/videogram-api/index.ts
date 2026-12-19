// Deployment verification marker: keep this entrypoint tracked by the Supabase deployment workflow.
import {
  handleAdminAssignModerationReport,
  handleAdminAssignRole,
  handleAdminGetDashboardOverview,
  handleAdminGetMyAccessProfile,
  handleAdminGetUserInspection,
  handleAdminListModerationQueue,
  handleAdminListStaffAndAuditLogs,
  handleAdminManageUserAccount,
  handleAdminResolveModerationAppeal,
  handleAdminSearchUsers,
  handleAdminTakeModerationAction,
  handleAdminTournamentOversightAction,
  handleAdminTournamentOversightOverview,
  handleSubmitModerationAppeal,
} from "./adminRoutes.ts";
import {
  handleAdminCreateOrPublishCompetition,
  handleAdminExportMonetizationReport,
  handleAdminGetMonetizationOverview,
  handleAdminProcessWithdrawal,
  handleAdminVerifyCreatorPayoutIdentity,
  handleAdminReviewCreatorEligibility,
  handleAdminScoreAndFinalizeAward,
  handleAdminSettleAdRevenuePool,
  handleAdminUpdateMonetizationConfig,
  handleCastRewardVote,
  handleClaimReferralCode,
  handleEnterRewardCompetition,
  handleGetCreatorDashboard,
  handleGetGiftStoreAndReceipts,
  handleGetRewardsHubAndLeaderboards,
  handleGetWithdrawals,
  handleRecordValidVideoView,
  handleRequestMpesaWithdrawal,
  handleSendVirtualGift,
  handleSubmitEligibilityAppeal,
} from "./creatorRewards.ts";
import { getSupabaseProjectRef, isSupabaseConfigured } from "./supabaseRest.ts";
import { CORS_HEADERS, jsonResponse } from "./rbac.ts";
import {
  handleAdminExportFinancialReport,
  handleAdminGetFinanceOverview,
  handleGetEscrowOrders,
  handleCreateEscrowOrder,
  handleAcceptEscrowOrder,
  handleReleaseEscrowOrder,
  handleRefundEscrowOrder,
  handleDisputeEscrowOrder,
  handleAdminResolveEscrowOrder,
  handleAdminGetDisputedEscrowOrders,
  handleAdminProcessRefundDecision,
  handleAdminReconcilePayment,
  handleGetWalletOverview,
  handleInitiateWalletDeposit,
  handleMpesaGatewayCallback,
  handleReconcilePendingPayments,
  handleRequestWalletRefund,
  handleVerifyTransactionStatus,
  isGatewayConfigured,
  missingGatewayCredentials,
} from "./walletAndMpesa.ts";

function extractRouteName(pathname: string): string {
  const cleaned = pathname
    .replace(/^\/+/, "")
    .replace(/^functions\/v1\//, "")
    .replace(/^videogram-api\/?/, "")
    .replace(/\/+$/, "");
  return cleaned || "healthz";
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }

  try {
    const url = new URL(req.url);
    const route = extractRouteName(url.pathname);

    switch (route) {
      case "healthz":
        return jsonResponse({
          ok: true,
          runtime: "supabase-edge",
          projectRef: getSupabaseProjectRef(),
          supabaseConfigured: isSupabaseConfigured(),
          gatewayConfigured: isGatewayConfigured(),
          missingGatewayKeys: missingGatewayCredentials(),
          timestamp: new Date().toISOString(),
        });

      // Wallet & Automated M-Pesa STK Gateway
      case "getWalletOverview":
        return await handleGetWalletOverview(req);
      case "initiateWalletDeposit":
        return await handleInitiateWalletDeposit(req);
      case "mpesaPaymentCallback":
      case "mpesaDarajaCallback":
        return await handleMpesaGatewayCallback(req);
      case "verifyTransactionStatus":
        return await handleVerifyTransactionStatus(req);
      case "reconcilePendingPayments":
        return await handleReconcilePendingPayments(req);
      case "requestWalletRefund":
        return await handleRequestWalletRefund(req);
      case "adminGetFinanceOverview":
        return await handleAdminGetFinanceOverview(req);
      case "adminProcessRefundDecision":
        return await handleAdminProcessRefundDecision(req);
      case "adminReconcilePayment":
        return await handleAdminReconcilePayment(req);
      case "adminExportFinancialReport":
        return await handleAdminExportFinancialReport(req);
      case "getEscrowOrders":
        return await handleGetEscrowOrders(req);
      case "createEscrowOrder":
        return await handleCreateEscrowOrder(req);
      case "acceptEscrowOrder":
        return await handleAcceptEscrowOrder(req);
      case "releaseEscrowOrder":
        return await handleReleaseEscrowOrder(req);
      case "refundEscrowOrder":
        return await handleRefundEscrowOrder(req);
      case "disputeEscrowOrder":
        return await handleDisputeEscrowOrder(req);
      case "adminResolveEscrowOrder":
        return await handleAdminResolveEscrowOrder(req);
      case "adminGetDisputedEscrowOrders":
        return await handleAdminGetDisputedEscrowOrders(req);

      // Staff RBAC, Dashboard, Moderation & Tournament Oversight
      case "adminGetMyAccessProfile":
        return await handleAdminGetMyAccessProfile(req);
      case "adminAssignRole":
        return await handleAdminAssignRole(req);
      case "adminListStaffAndAuditLogs":
        return await handleAdminListStaffAndAuditLogs(req);
      case "adminGetDashboardOverview":
        return await handleAdminGetDashboardOverview(req);
      case "adminSearchUsers":
        return await handleAdminSearchUsers(req);
      case "adminGetUserInspection":
        return await handleAdminGetUserInspection(req);
      case "adminManageUserAccount":
        return await handleAdminManageUserAccount(req);
      case "adminListModerationQueue":
        return await handleAdminListModerationQueue(req);
      case "adminAssignModerationReport":
        return await handleAdminAssignModerationReport(req);
      case "adminTakeModerationAction":
        return await handleAdminTakeModerationAction(req);
      case "submitModerationAppeal":
        return await handleSubmitModerationAppeal(req);
      case "adminResolveModerationAppeal":
        return await handleAdminResolveModerationAppeal(req);
      case "adminTournamentOversightOverview":
        return await handleAdminTournamentOversightOverview(req);
      case "adminTournamentOversightAction":
        return await handleAdminTournamentOversightAction(req);

      // Creator Rewards, Gifts, Competitions, Referrals & M-Pesa Withdrawals
      case "getCreatorDashboard":
        return await handleGetCreatorDashboard(req);
      case "submitEligibilityAppeal":
        return await handleSubmitEligibilityAppeal(req);
      case "recordValidVideoView":
        return await handleRecordValidVideoView(req);
      case "getGiftStoreAndReceipts":
        return await handleGetGiftStoreAndReceipts(req);
      case "sendVirtualGift":
        return await handleSendVirtualGift(req);
      case "getRewardsHubAndLeaderboards":
        return await handleGetRewardsHubAndLeaderboards(req);
      case "enterRewardCompetition":
        return await handleEnterRewardCompetition(req);
      case "castRewardVote":
        return await handleCastRewardVote(req);
      case "claimReferralCode":
        return await handleClaimReferralCode(req);
      case "getWithdrawals":
        return await handleGetWithdrawals(req);
      case "requestMpesaWithdrawal":
        return await handleRequestMpesaWithdrawal(req);

      // Admin Creator Monetization & Payouts
      case "adminGetMonetizationOverview":
        return await handleAdminGetMonetizationOverview(req);
      case "adminUpdateMonetizationConfig":
        return await handleAdminUpdateMonetizationConfig(req);
      case "adminReviewCreatorEligibility":
        return await handleAdminReviewCreatorEligibility(req);
      case "adminCreateOrPublishCompetition":
        return await handleAdminCreateOrPublishCompetition(req);
      case "adminScoreAndFinalizeAward":
        return await handleAdminScoreAndFinalizeAward(req);
      case "adminSettleAdRevenuePool":
        return await handleAdminSettleAdRevenuePool(req);
      case "adminProcessWithdrawal":
        return await handleAdminProcessWithdrawal(req);
      case "adminVerifyCreatorPayoutIdentity":
        return await handleAdminVerifyCreatorPayoutIdentity(req);
      case "adminExportMonetizationReport":
        return await handleAdminExportMonetizationReport(req);

      default:
        return jsonResponse({ error: `Unknown endpoint '${route}'.` }, 404);
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : "Internal server error";
    return jsonResponse({ error: message }, 500);
  }
});
