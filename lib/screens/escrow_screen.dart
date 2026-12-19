import 'dart:math';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/escrow_service.dart';
import '../services/post_service.dart';

class EscrowScreen extends StatefulWidget {
  const EscrowScreen({super.key});
  @override
  State<EscrowScreen> createState() => _EscrowScreenState();
}

class _EscrowScreenState extends State<EscrowScreen> {
  late Future<List<Map<String, dynamic>>> orders;
  String get uid => Supabase.instance.client.auth.currentUser!.id;
  @override
  void initState() { super.initState(); orders = EscrowService.instance.loadOrders(); }

  Future<void> refresh() async {
    final next = EscrowService.instance.loadOrders();
    setState(() => orders = next);
    await next;
  }

  Future<void> createOrder() async {
    final created = await showModalBottomSheet<bool>(context: context, isScrollControlled: true,
      backgroundColor: const Color(0xFF171A23),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (_) => _CreateEscrowSheet(onCreated: () {}));
    if (created == true && mounted) {
      setState(() => orders = EscrowService.instance.loadOrders());
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Escrow funded. Funds are held in your wallet until release or resolution.')));
    }
  }

  Future<void> action(Map<String, dynamic> order, String kind) async {
    final id = order['id'].toString();
    final amount = ((order['amount_minor_units'] as num?)?.toInt() ?? 0) / 100;
    final title = order['title']?.toString() ?? 'Escrow order';
    if (kind == 'release' || kind == 'refund') {
      final accepted = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        title: Text(kind == 'release' ? 'Release escrow funds?' : 'Refund escrow funds?'),
        content: Text(kind == 'release'
          ? 'Release KES ${amount.toStringAsFixed(2)} to the seller for “$title”? This action cannot be reversed.'
          : 'Cancel “$title” and return KES ${amount.toStringAsFixed(2)} to your available wallet balance?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep funds held')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(kind == 'release' ? 'Release funds' : 'Refund me')),
        ],
      ));
      if (accepted != true) return;
    }
    String note = '';
    if (kind == 'dispute') {
      final controller = TextEditingController();
      final result = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Open an escrow dispute'),
        content: TextField(controller: controller, maxLines: 4, maxLength: 2000,
          decoration: const InputDecoration(labelText: 'Explain the issue')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('Submit dispute')),
        ],
      ));
      controller.dispose();
      if (result == null) return;
      note = result;
    }
    try {
      if (kind == 'accept') await EscrowService.instance.accept(id);
      if (kind == 'release') await EscrowService.instance.release(id);
      if (kind == 'refund') await EscrowService.instance.refund(id);
      if (kind == 'dispute') await EscrowService.instance.dispute(id, note);
      if (mounted) {
        setState(() => orders = EscrowService.instance.loadOrders());
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
          kind == 'accept' ? 'Seller accepted the escrow terms.' : kind == 'release' ? 'Funds released to seller.' : kind == 'refund' ? 'Funds refunded to your wallet.' : 'Dispute submitted. Funds remain held.')));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Escrow')),
    floatingActionButton: FloatingActionButton.extended(onPressed: createOrder,
      icon: const Icon(Icons.shield_outlined), label: const Text('New escrow')),
    body: FutureBuilder<List<Map<String, dynamic>>>(future: orders,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.cloud_off_rounded, size: 48, color: Color(0xFFFF7890)),
          const SizedBox(height: 10), const Text('Could not load escrow orders.'),
          TextButton(onPressed: refresh, child: const Text('Retry')),
        ]));
        final items = snapshot.data ?? [];
        if (items.isEmpty) return ListView(padding: const EdgeInsets.all(24), children: const [
          SizedBox(height: 60), Center(child: Icon(Icons.shield_moon_outlined, size: 64, color: Color(0xFFFF7890))),
          SizedBox(height: 16), Center(child: Text('Trade with added protection', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
          SizedBox(height: 8), Center(child: Text('Fund an escrow order from your wallet. Funds stay held until you approve release or a dispute is resolved.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60, height: 1.45))),
        ]);
        return RefreshIndicator(onRefresh: refresh, child: ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 100),
          children: items.map((order) {
            final buyer = order['buyer_uid']?.toString() == uid;
            final amount = ((order['amount_minor_units'] as num?)?.toInt() ?? 0) / 100;
            final status = order['status']?.toString() ?? 'funded';
            final sellerData = order['seller'] as Map<String, dynamic>? ?? {};
            final buyerData = order['buyer'] as Map<String, dynamic>? ?? {};
            final counterpart = buyer ? sellerData : buyerData;
            final counterpartName = counterpart['username']?.toString() ?? (buyer ? 'seller' : 'buyer');
            return Card(margin: const EdgeInsets.only(bottom: 12), child: Padding(padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width: 40, height: 40, decoration: BoxDecoration(
                    color: const Color(0xFFFF3158).withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
                    child: const Icon(Icons.shield_rounded, color: Color(0xFFFF7890))),
                  const SizedBox(width: 10), Expanded(child: Text(order['title']?.toString() ?? 'Escrow order',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
                  _StatusPill(status: status),
                ]),
                const SizedBox(height: 10),
                Text('KES ${amount.toStringAsFixed(2)}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFFFF7890))),
                Text(buyer ? 'Seller: @$counterpartName' : 'Buyer: @$counterpartName', style: const TextStyle(color: Colors.white60)),
                if ((order['description'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8), Text(order['description'].toString(), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70)),
                ],
                if (status == 'disputed') ...[
                  const SizedBox(height: 12), const Text('Funds remain held while the dispute awaits authorized review.', style: TextStyle(color: Colors.orangeAccent)),
                ],
                if (status == 'funded') ...[
                  const SizedBox(height: 10),
                  Text(buyer ? 'Waiting for the seller to accept the order.' : 'Review the order terms before accepting.',
                    style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (!buyer) FilledButton.icon(onPressed: () => action(order, 'accept'),
                      icon: const Icon(Icons.handshake_outlined), label: const Text('Accept order')),
                    if (buyer) OutlinedButton.icon(onPressed: () => action(order, 'refund'),
                      icon: const Icon(Icons.undo_rounded), label: const Text('Cancel & refund')),
                    OutlinedButton.icon(onPressed: () => action(order, 'dispute'),
                      icon: const Icon(Icons.gavel_rounded), label: const Text('Dispute')),
                  ]),
                ],
                if (status == 'accepted') ...[
                  const SizedBox(height: 12),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    if (buyer) FilledButton.icon(onPressed: () => action(order, 'release'),
                      icon: const Icon(Icons.check_circle_outline), label: const Text('Release funds')),
                    OutlinedButton.icon(onPressed: () => action(order, 'dispute'),
                      icon: const Icon(Icons.gavel_rounded), label: const Text('Dispute')),
                  ]),
                ],
              ]),
            ));
          }).toList()),
        );
      }),
  );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});
  final String status;
  @override
  Widget build(BuildContext context) {
    final label = status.replaceAll('_', ' ').toUpperCase();
    return Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(color: status == 'funded' ? const Color(0x22FF7890) : const Color(0x2216C79A),
        borderRadius: BorderRadius.circular(20), border: Border.all(color: status == 'funded' ? const Color(0x55FF7890) : const Color(0x5516C79A))),
      child: Text(label, style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: .5)));
  }
}

class _CreateEscrowSheet extends StatefulWidget {
  const _CreateEscrowSheet({required this.onCreated});
  final VoidCallback onCreated;
  @override
  State<_CreateEscrowSheet> createState() => _CreateEscrowSheetState();
}
class _CreateEscrowSheetState extends State<_CreateEscrowSheet> {
  final sellerSearch = TextEditingController();
  final amount = TextEditingController();
  final title = TextEditingController();
  final description = TextEditingController();
  List<Map<String, dynamic>> results = [];
  Map<String, dynamic>? selectedSeller;
  bool searching = false;
  bool submitting = false;
  @override
  void dispose() { sellerSearch.dispose(); amount.dispose(); title.dispose(); description.dispose(); super.dispose(); }

  Future<void> searchSeller() async {
    final query = sellerSearch.text.trim();
    if (query.isEmpty) return;
    setState(() => searching = true);
    try {
      final rows = await PostService.instance.searchProfiles(query);
      if (mounted) setState(() => results = rows);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Creator search failed.')));
    } finally { if (mounted) setState(() => searching = false); }
  }

  Future<void> submit() async {
    final value = int.tryParse(amount.text.trim());
    if (selectedSeller == null || value == null || value < 1 || value > 5000000 || title.text.trim().length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Choose a seller and enter a valid amount and order title.')));
      return;
    }
    setState(() => submitting = true);
    showDialog<void>(context: context, barrierDismissible: false,
      builder: (_) => const _EscrowSecuringDialog());
    try {
      final key = List<int>.generate(16, (_) => Random.secure().nextInt(256))
        .map((v) => v.toRadixString(16).padLeft(2, '0')).join();
      await EscrowService.instance.createOrder(
        sellerUid: selectedSeller!['id'].toString(), amountKes: value,
        title: title.text.trim(), description: description.text.trim(), idempotencyKey: key);
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (mounted) {
        Navigator.of(context).pop();
        widget.onCreated();
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
      }
    } finally { if (mounted) setState(() => submitting = false); }
  }

  @override
  Widget build(BuildContext context) => SafeArea(child: Padding(
    padding: EdgeInsets.fromLTRB(18, 18, 18, MediaQuery.viewInsetsOf(context).bottom + 18),
    child: SizedBox(height: MediaQuery.sizeOf(context).height * .78,
      child: Column(children: [
        Row(children: [
          const Expanded(child: Text('Create protected escrow', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
        ]),
        const SizedBox(height: 6),
        const Text('Wallet funds are held until you approve release or an authorized dispute decision is made.', style: TextStyle(color: Colors.white60)),
        const SizedBox(height: 12),
        Expanded(child: ListView(children: [
          TextField(controller: sellerSearch, decoration: const InputDecoration(labelText: 'Find seller by username', hintText: 'Type username')),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: searching ? null : searchSeller,
            icon: searching ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.search),
            label: Text(searching ? 'Searching…' : 'Search creators')),
          if (selectedSeller != null) Card(child: ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: Text('@${selectedSeller!['username']}'),
            subtitle: const Text('Selected seller'),
            trailing: IconButton(onPressed: () => setState(() => selectedSeller = null), icon: const Icon(Icons.close)),
          )),
          ...results.map((profile) => ListTile(
            leading: CircleAvatar(
              backgroundImage: profile['photo_url'] is String ? NetworkImage(profile['photo_url'] as String) : null,
              child: profile['photo_url'] == null ? Text((profile['username']?.toString() ?? 'C')[0].toUpperCase()) : null),
            title: Text('@${profile['username'] ?? 'creator'}'),
            subtitle: Text(profile['full_name']?.toString() ?? ''),
            trailing: const Icon(Icons.add_circle_outline),
            onTap: () => setState(() { selectedSeller = profile; results = []; }),
          )),
          const SizedBox(height: 10),
          TextField(controller: amount, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Amount (KES)', prefixText: 'KES ')),
          const SizedBox(height: 10),
          TextField(controller: title, maxLength: 140, decoration: const InputDecoration(labelText: 'What are you buying?')),
          const SizedBox(height: 10),
          TextField(controller: description, maxLines: 4, maxLength: 5000,
            decoration: const InputDecoration(labelText: 'Order details / terms')),
        ])),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, child: FilledButton.icon(onPressed: submitting ? null : submit,
          icon: submitting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.lock_rounded),
          label: Text(submitting ? 'Securing funds…' : 'Fund escrow from wallet'))),
      ]),
    ),
  ));
}
class _EscrowSecuringDialog extends StatefulWidget {
  const _EscrowSecuringDialog();
  @override
  State<_EscrowSecuringDialog> createState() => _EscrowSecuringDialogState();
}
class _EscrowSecuringDialogState extends State<_EscrowSecuringDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController pulse = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 1200))..repeat(reverse: true);
  late final Animation<double> scale = Tween<double>(begin: .92, end: 1.04).animate(
    CurvedAnimation(parent: pulse, curve: Curves.easeInOut));
  @override
  void dispose() { pulse.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: const Color(0xFF171A23),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
    child: Padding(padding: const EdgeInsets.all(24), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        ScaleTransition(scale: scale, child: Container(width: 84, height: 84,
          decoration: BoxDecoration(shape: BoxShape.circle,
            color: const Color(0xFFFF3158).withValues(alpha: .14),
            border: Border.all(color: const Color(0xFFFF7890), width: 1.5)),
          child: const Icon(Icons.shield_rounded, size: 46, color: Color(0xFFFF7890)))),
        const SizedBox(height: 18),
        const Text('Securing your escrow', textAlign: TextAlign.center,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        const Text('Funds are being reserved from your available wallet balance. Please wait for the secure confirmation.',
          textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, height: 1.45)),
        const SizedBox(height: 18),
        const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2.2, color: Color(0xFFFF7890))),
          SizedBox(width: 10), Text('Verifying wallet hold…', style: TextStyle(fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 16),
        Container(width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(color: const Color(0xFF10131A), borderRadius: BorderRadius.circular(12)),
          child: const Column(children: [
            Icon(Icons.verified_user_outlined, color: Color(0xFFFF7890), size: 18),
            SizedBox(height: 4), Text('Secured by Z3x Team', style: TextStyle(fontWeight: FontWeight.w800)),
            Text('Development & Maintenance', style: TextStyle(color: Colors.white54, fontSize: 11)),
          ])),
      ],
    )),
  );
}
