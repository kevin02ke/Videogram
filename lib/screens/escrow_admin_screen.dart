import 'package:flutter/material.dart';
import '../services/escrow_service.dart';

class EscrowAdminScreen extends StatefulWidget {
  const EscrowAdminScreen({super.key});
  @override
  State<EscrowAdminScreen> createState() => _EscrowAdminScreenState();
}
class _EscrowAdminScreenState extends State<EscrowAdminScreen> {
  late Future<List<Map<String, dynamic>>> orders;
  @override
  void initState() { super.initState(); orders = EscrowService.instance.loadDisputedOrders(); }
  Future<void> refresh() async {
    final next = EscrowService.instance.loadDisputedOrders();
    setState(() => orders = next);
    await next;
  }

  Future<void> resolve(Map<String, dynamic> order, String decision) async {
    final noteController = TextEditingController();
    final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(decision == 'release' ? 'Resolve: release to seller' : 'Resolve: refund buyer'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text('This decision moves the escrow funds and closes the dispute. Please record a short reason.'),
        const SizedBox(height: 12),
        TextField(controller: noteController, maxLines: 4, maxLength: 2000,
          decoration: const InputDecoration(labelText: 'Resolution reason')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm resolution')),
      ],
    ));
    final note = noteController.text.trim();
    noteController.dispose();
    if (accepted != true) return;
    try {
      await EscrowService.instance.adminResolve(order['id'].toString(), decision, note);
      if (mounted) {
        setState(() => orders = EscrowService.instance.loadDisputedOrders());
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Escrow dispute resolved and ledger updated.')));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Escrow review • Staff'),
      actions: [IconButton(onPressed: refresh, icon: const Icon(Icons.refresh_rounded))]),
    body: FutureBuilder<List<Map<String, dynamic>>>(future: orders,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return ListView(padding: const EdgeInsets.all(24), children: const [
          SizedBox(height: 80), Center(child: Icon(Icons.lock_outline_rounded, size: 54, color: Color(0xFFFF7890))),
          SizedBox(height: 14), Center(child: Text('Staff finance access required', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
          SizedBox(height: 8), Center(child: Text('This review queue is restricted to authorized finance administrators.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60))),
        ]);
        final items = snapshot.data ?? [];
        if (items.isEmpty) return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.verified_user_outlined, size: 58, color: Color(0xFFFF7890)),
          SizedBox(height: 12), Text('No disputed escrow orders'),
          SizedBox(height: 5), Text('All disputes are currently resolved.', style: TextStyle(color: Colors.white54)),
        ]));
        return RefreshIndicator(onRefresh: refresh, child: ListView(padding: const EdgeInsets.all(14),
          children: items.map((order) {
            final amount = ((order['amount_minor_units'] as num?)?.toInt() ?? 0) / 100;
            final buyer = order['buyer'] as Map<String, dynamic>? ?? {};
            final seller = order['seller'] as Map<String, dynamic>? ?? {};
            final events = List<Map<String, dynamic>>.from(order['escrow_events'] ?? []);
            final disputes = events.where((event) => event['event_type'] == 'disputed').toList();
            final disputeNote = disputes.isEmpty ? '' : disputes.last['note']?.toString() ?? '';
            return Card(margin: const EdgeInsets.only(bottom: 12), child: Padding(padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.gavel_rounded, color: Colors.orangeAccent),
                  const SizedBox(width: 8), Expanded(child: Text(order['title']?.toString() ?? 'Escrow dispute',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                  const _DisputeTag(),
                ]),
                const SizedBox(height: 10),
                Text('KES ${amount.toStringAsFixed(2)}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFFFF7890))),
                Text('Buyer: @${buyer['username'] ?? 'buyer'} • Seller: @${seller['username'] ?? 'seller'}',
                  style: const TextStyle(color: Colors.white60)),
                if ((order['description'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8), Text(order['description'].toString(), style: const TextStyle(color: Colors.white70)),
                ],
                if (disputeNote.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('Dispute reason', style: TextStyle(fontWeight: FontWeight.w800, color: Colors.orangeAccent)),
                  const SizedBox(height: 4), Text(disputeNote, style: const TextStyle(color: Colors.white70, height: 1.4)),
                ],
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(onPressed: () => resolve(order, 'release'),
                    icon: const Icon(Icons.payments_outlined), label: const Text('Release to seller')),
                  OutlinedButton.icon(onPressed: () => resolve(order, 'refund'),
                    icon: const Icon(Icons.undo_rounded), label: const Text('Refund buyer')),
                ]),
              ]),
            ));
          }).toList()),
        );
      }),
  );
}

class _DisputeTag extends StatelessWidget {
  const _DisputeTag();
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(color: const Color(0x22FFB74D), borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0x55FFB74D))),
    child: const Text('DISPUTED', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.orangeAccent)));
}
