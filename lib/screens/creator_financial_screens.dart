import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/monetization_service.dart';

String _kesFromMinor(dynamic value) {
  final minor = value is num ? value.toInt() : int.tryParse(value?.toString() ?? '') ?? 0;
  return 'KSh ' + (minor / 100).toStringAsFixed(2);
}

class GiftStoreScreen extends StatefulWidget {
  const GiftStoreScreen({super.key, this.recipientUid, this.recipientName});
  final String? recipientUid;
  final String? recipientName;
  @override
  State<GiftStoreScreen> createState() => _GiftStoreScreenState();
}

class _GiftStoreScreenState extends State<GiftStoreScreen> {
  late Future<Map<String, dynamic>> store;
  bool sending = false;
  @override
  void initState() {
    super.initState();
    store = MonetizationService.instance.giftStoreAndReceipts();
  }

  Future<void> refresh() async {
    final next = MonetizationService.instance.giftStoreAndReceipts();
    setState(() => store = next);
    await next;
  }

  Future<void> sendGift(Map<String, dynamic> gift) async {
    if (sending || widget.recipientUid == null) return;
    var quantity = 1;
    var acknowledged = false;
    final accepted = await showDialog<bool>(context: context, builder: (dialogContext) =>
      StatefulBuilder(builder: (dialogContext, setDialogState) => AlertDialog(
        title: Text('Send ' + (gift['name']?.toString() ?? 'gift')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('To ' + (widget.recipientName ?? 'creator') + '. The gift will be charged to your Videogram Wallet.'),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            value: quantity,
            decoration: const InputDecoration(labelText: 'Quantity'),
            items: List.generate(20, (i) => DropdownMenuItem(value: i + 1, child: Text((i + 1).toString()))),
            onChanged: (value) => setDialogState(() => quantity = value ?? 1),
          ),
          const SizedBox(height: 10),
          Text('Creator receives ' + (gift['creatorSharePct']?.toString() ?? '80') +
            '% of the eligible gift value. The platform share and any fee are shown in the receipt.'),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: acknowledged,
            onChanged: (value) => setDialogState(() => acknowledged = value == true),
            title: const Text('I understand the creator/platform split.'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: acknowledged ? () => Navigator.pop(dialogContext, true) : null,
            child: const Text('Send gift')),
        ],
      )));
    if (accepted != true || !mounted) return;
    setState(() => sending = true);
    try {
      await MonetizationService.instance.sendVirtualGift(
        giftId: gift['giftId'].toString(), recipientUid: widget.recipientUid!,
        quantity: quantity);
      await refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Gift sent successfully.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Gift store'), actions: [
      IconButton(onPressed: refresh, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: FutureBuilder<Map<String, dynamic>>(future: store, builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Gift store could not load.'),
        TextButton(onPressed: refresh, child: const Text('Try again')),
      ]));
      final data = snapshot.data ?? {};
      final catalog = List<Map<String, dynamic>>.from(data['catalog'] ?? []);
      final receipts = List<Map<String, dynamic>>.from(data['receipts'] ?? []);
      final balance = data['walletAvailableMinorUnits'];
      return ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Videogram gifts', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text('Wallet balance: ' + _kesFromMinor(balance)),
          Text('Creator share: ' + (data['giftCreatorSharePct']?.toString() ?? '80') +
            '% · Platform share: ' + (data['giftPlatformSharePct']?.toString() ?? '20') + '%',
            style: const TextStyle(color: Colors.white60)),
          if (widget.recipientUid == null) const Padding(padding: EdgeInsets.only(top: 8),
            child: Text('Open a creator profile and choose Send gift to send a gift.',
              style: TextStyle(color: Colors.white60))),
        ]))),
        const SizedBox(height: 10),
        if (catalog.isEmpty) const Text('No gifts are currently available.'),
        ...catalog.map((gift) => Card(child: ListTile(
          leading: CircleAvatar(child: const Icon(Icons.card_giftcard_rounded)),
          title: Text(gift['name']?.toString() ?? 'Gift'),
          subtitle: Text(_kesFromMinor(gift['priceMinorUnits']) +
            ' · Creator share ' + (data['giftCreatorSharePct']?.toString() ?? '80') + '%'),
          trailing: widget.recipientUid == null ? null : FilledButton(
            onPressed: sending ? null : () => sendGift(gift), child: Text(sending ? 'Sending…' : 'Send')),
        ))),
        const SizedBox(height: 18),
        const Text('Gift receipts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        if (receipts.isEmpty) const Padding(padding: EdgeInsets.only(top: 8),
          child: Text('Your sent and received gifts will appear here.', style: TextStyle(color: Colors.white60))),
        ...receipts.map((receipt) {
          final sent = receipt['senderUid']?.toString() == Supabase.instance.client.auth.currentUser?.id;
          final giftName = receipt['giftName']?.toString() ?? 'Gift';
          final other = sent ? receipt['recipientName']?.toString() ?? 'creator'
            : receipt['senderName']?.toString() ?? 'user';
          return ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: Text((sent ? 'Sent ' : 'Received ') + giftName + ' ' + (sent ? 'to ' : 'from ') + other),
            subtitle: Text(_kesFromMinor(receipt['grossMinorUnits']) +
              ' · ' + (receipt['status']?.toString() ?? 'completed')),
          );
        }),
      ]);
    }),
  );
}

class CreatorWithdrawalScreen extends StatefulWidget {
  const CreatorWithdrawalScreen({super.key});
  @override
  State<CreatorWithdrawalScreen> createState() => _CreatorWithdrawalScreenState();
}

class _CreatorWithdrawalScreenState extends State<CreatorWithdrawalScreen> {
  late Future<Map<String, dynamic>> data;
  final amount = TextEditingController(text: '200');
  final phone = TextEditingController();
  final fullName = TextEditingController();
  bool submitting = false;
  @override
  void initState() {
    super.initState();
    data = MonetizationService.instance.getWithdrawals();
  }
  @override
  void dispose() {
    amount.dispose(); phone.dispose(); fullName.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    final next = MonetizationService.instance.getWithdrawals();
    setState(() => data = next);
    await next;
  }

  Future<void> submit(Map<String, dynamic> details) async {
    if (submitting) return;
    final kes = int.tryParse(amount.text.trim());
    final minimum = ((details['minWithdrawalMinorUnits'] as num?)?.toInt() ?? 20000) / 100;
    if (kes == null || kes < minimum) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Minimum withdrawal is KSh ' + minimum.toStringAsFixed(0) + '.')));
      return;
    }
    if (phone.text.trim().isEmpty || fullName.text.trim().length < 3) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter the M-Pesa number and legal account name.')));
      return;
    }
    final grossMinor = kes * 100;
    final flatFee = (details['withdrawalFeeFlatMinorUnits'] as num?)?.toInt() ?? 0;
    final feeMinor = (grossMinor - 100).clamp(0, flatFee);
    final netMinor = grossMinor - feeMinor;
    final confirmed = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Confirm withdrawal'),
      content: Text('Gross: ' + _kesFromMinor(grossMinor) + '\nFee: ' + _kesFromMinor(feeMinor) +
        '\nNet payout: ' + _kesFromMinor(netMinor) + '\n\nDestination: ' + phone.text.trim() +
        '\nName: ' + fullName.text.trim() + '\n\nProcessing target: ' +
        (details['processingTargetText']?.toString() ?? 'After approval')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Request')),
      ],
    ));
    if (confirmed != true || !mounted) return;
    setState(() => submitting = true);
    try {
      await MonetizationService.instance.requestMpesaWithdrawal(
        amountKes: kes, phoneNumber: phone.text, payoutFullName: fullName.text);
      await refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Withdrawal request submitted for review.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Creator withdrawals'), actions: [
      IconButton(onPressed: refresh, icon: const Icon(Icons.refresh_rounded)),
    ]),
    body: FutureBuilder<Map<String, dynamic>>(future: data, builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('Withdrawal details could not load.'),
        TextButton(onPressed: refresh, child: const Text('Try again')),
      ]));
      final details = snapshot.data ?? {};
      final available = (details['walletAvailableMinorUnits'] as num?)?.toInt() ?? 0;
      final minMinor = (details['minWithdrawalMinorUnits'] as num?)?.toInt() ?? 20000;
      final feeMinor = (details['withdrawalFeeFlatMinorUnits'] as num?)?.toInt() ?? 0;
      final payoutVerified = details['payoutVerified'] == true;
      final withdrawals = List<Map<String, dynamic>>.from(details['withdrawals'] ?? []);
      return ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Available creator balance', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(_kesFromMinor(available), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900)),
          Text('Minimum: ' + _kesFromMinor(minMinor) + ' · Fee: ' + _kesFromMinor(feeMinor)),
          Text(payoutVerified ? 'Payout identity verified.' : 'Payout identity is not yet verified; finance review is required.',
            style: TextStyle(color: payoutVerified ? Colors.greenAccent : Colors.orangeAccent)),
        ]))),
        const SizedBox(height: 12),
        TextField(controller: amount, keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Gross amount (KES)', prefixText: 'KES ')),
        const SizedBox(height: 10),
        TextField(controller: fullName, textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(labelText: 'Legal name on M-Pesa', hintText: details['payoutFullName']?.toString().isNotEmpty == true ? details['payoutFullName'].toString() : 'Full legal name')),
        const SizedBox(height: 10),
        TextField(controller: phone, keyboardType: TextInputType.phone,
          decoration: InputDecoration(labelText: 'M-Pesa number', hintText: details['payoutMsisdnMasked']?.toString().isNotEmpty == true ? details['payoutMsisdnMasked'].toString() : '07XXXXXXXX')),
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: submitting ? null : () => submit(details),
          icon: submitting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.payments_outlined),
          label: Text(submitting ? 'Submitting…' : 'Request withdrawal')),
        const Padding(padding: EdgeInsets.only(top: 8), child: Text(
          'Target: 1–3 business days after approval; this is not a guarantee. Fees are shown before you confirm.',
          style: TextStyle(color: Colors.white60, fontSize: 12))),
        const SizedBox(height: 18),
        const Text('Withdrawal history', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        if (withdrawals.isEmpty) const Text('No withdrawal requests yet.', style: TextStyle(color: Colors.white60)),
        ...withdrawals.map((item) => ListTile(
          leading: const Icon(Icons.receipt_long_outlined),
          title: Text(_kesFromMinor(item['grossAmountMinorUnits']) + ' · ' + (item['status']?.toString() ?? 'requested')),
          subtitle: Text('Net ' + _kesFromMinor(item['netPayoutMinorUnits']) +
            ' · ' + (item['msisdnMasked']?.toString() ?? 'M-Pesa destination masked')),
        )),
      ]);
    }),
  );
}
