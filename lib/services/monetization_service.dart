import 'dart:math';
import 'package:supabase_flutter/supabase_flutter.dart';

class MonetizationService {
  MonetizationService._();
  static final instance = MonetizationService._();
  final SupabaseClient client = Supabase.instance.client;
  String get userId => client.auth.currentUser!.id;

  Future<Map<String, dynamic>> _edge(String route, [Map<String, dynamic>? body]) async {
    final response = await client.functions.invoke('videogram-api/$route', body: body ?? <String, dynamic>{});
    final data = response.data;
    if (data is Map) {
      final map = Map<String, dynamic>.from(data);
      if (response.status >= 400 || map['error'] != null) {
        throw Exception(map['error']?.toString() ?? 'Request failed (${response.status}).');
      }
      return map;
    }
    if (response.status >= 400) throw Exception('Request failed (${response.status}).');
    return <String, dynamic>{};
  }

  Future<Map<String, dynamic>> walletOverview() => _edge('getWalletOverview');
  Future<Map<String, dynamic>> verifyTransactionStatus(String transactionId) =>
      _edge('verifyTransactionStatus', {'transactionId': transactionId});
  Future<Map<String, dynamic>> creatorDashboard() => _edge('getCreatorDashboard');
  Future<Map<String, dynamic>> giftStoreAndReceipts() => _edge('getGiftStoreAndReceipts');

  Future<Map<String, dynamic>> sendVirtualGift({required String giftId, required String recipientUid, required int quantity, String? targetContentId}) =>
      _edge('sendVirtualGift', {
        'giftId': giftId, 'recipientUid': recipientUid, 'quantity': quantity,
        'targetContentId': targetContentId, 'acknowledgedDisclosure': true,
      });

  Future<Map<String, dynamic>> getWithdrawals() => _edge('getWithdrawals');

  Future<Map<String, dynamic>> requestMpesaWithdrawal({required int amountKes, required String phoneNumber, required String payoutFullName}) =>
      _edge('requestMpesaWithdrawal', {
        'amountKes': amountKes, 'phoneNumber': phoneNumber.trim(),
        'payoutFullName': payoutFullName.trim(),
      });

  Future<Map<String, dynamic>> rewardsHub() => _edge('getRewardsHubAndLeaderboards');
  Future<Map<String, dynamic>> enterCompetition(String id) => _edge('enterRewardCompetition', {'competitionId': id});

  Future<Map<String, dynamic>> deposit({required int amountKes, required String phone}) {
    final random = Random.secure();
    final key = List<int>.generate(16, (_) => random.nextInt(256))
        .map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return _edge('initiateWalletDeposit', {
      'amountKes': amountKes, 'phoneNumber': phone.trim(), 'idempotencyKey': key,
    });
  }

  Future<List<Map<String, dynamic>>> verifiedSubscriptions() async {
    final rows = await client.from('verified_subscriptions')
        .select('id,tier_key,price_kes,status,verification_status,started_at,expires_at,created_at')
        .eq('user_id', userId).order('created_at', ascending: false).limit(5);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<Map<String, dynamic>> purchaseVerifiedSubscription(String tierKey) async {
    final result = await client.rpc('videogram_purchase_verified_subscription',
      params: {'p_tier_key': tierKey});
    if (result is Map) return Map<String, dynamic>.from(result);
    return <String, dynamic>{};
  }

  Future<List<Map<String, dynamic>>> tournaments() async {
    final rows = await client.from('tournaments')
        .select('id,title,description,game_title,format,rules,entry_requirements,status,organizer_uid,organizer_name,max_participants,min_participants,approval_required,registration_deadline,starts_at,ends_at,prize_summary,entry_fee_minor_units,is_cash_prize')
        .order('starts_at', ascending: true, nullsFirst: false).limit(50);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> myRegistrations() async {
    final rows = await client.from('tournament_registrations')
        .select('id,tournament_id,status,registered_at').eq('player_uid', userId);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> registerTournament(Map<String, dynamic> tournament) async {
    final profile = await client.from('profiles')
        .select('username,full_name').eq('id', userId).single();
    final id = 'reg_${tournament['id']}_$userId';
    final approval = tournament['approval_required'] == true;
    await client.from('tournament_registrations').insert({
      'id': id, 'tournament_id': tournament['id'], 'player_uid': userId,
      'username': profile['username'] ?? 'player',
      'full_name': profile['full_name'] ?? profile['username'] ?? 'Videogram player',
      'status': approval ? 'pending' : 'approved',
    });
  }
}
