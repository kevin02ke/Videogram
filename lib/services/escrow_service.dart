import 'package:supabase_flutter/supabase_flutter.dart';

class EscrowService {
  EscrowService._();
  static final instance = EscrowService._();
  final SupabaseClient client = Supabase.instance.client;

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

  Future<List<Map<String, dynamic>>> loadOrders() async {
    final data = await _edge('getEscrowOrders');
    return List<Map<String, dynamic>>.from(data['orders'] ?? []);
  }

  Future<Map<String, dynamic>> createOrder({
    required String sellerUid,
    required int amountKes,
    required String title,
    required String description,
    required String idempotencyKey,
  }) => _edge('createEscrowOrder', {
    'sellerUid': sellerUid,
    'amountKes': amountKes,
    'title': title,
    'description': description,
    'idempotencyKey': idempotencyKey,
  });

  Future<Map<String, dynamic>> accept(String escrowId) =>
    _edge('acceptEscrowOrder', {'escrowId': escrowId});

  Future<Map<String, dynamic>> release(String escrowId) =>
    _edge('releaseEscrowOrder', {'escrowId': escrowId});

  Future<Map<String, dynamic>> refund(String escrowId) =>
    _edge('refundEscrowOrder', {'escrowId': escrowId});

  Future<Map<String, dynamic>> dispute(String escrowId, String note) =>
    _edge('disputeEscrowOrder', {'escrowId': escrowId, 'note': note});

  Future<List<Map<String, dynamic>>> loadDisputedOrders() async {
    final data = await _edge('adminGetDisputedEscrowOrders');
    return List<Map<String, dynamic>>.from(data['orders'] ?? []);
  }

  Future<Map<String, dynamic>> adminResolve(String escrowId, String resolution, String note) =>
    _edge('adminResolveEscrowOrder', {'escrowId': escrowId, 'resolution': resolution, 'note': note});
}
