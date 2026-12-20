import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/monetization_service.dart';
import 'creator_financial_screens.dart';
import 'escrow_screen.dart';

class EarnScreen extends StatefulWidget {
  const EarnScreen({super.key});
  @override
  State<EarnScreen> createState() => _EarnScreenState();
}

class _EarnScreenState extends State<EarnScreen> with SingleTickerProviderStateMixin {
  late final TabController tabs;
  late Future<Map<String, dynamic>> wallet;
  late Future<Map<String, dynamic>> creator;
  late Future<Map<String, dynamic>> rewards;
  late Future<List<Map<String, dynamic>>> tournaments;
  late Future<List<Map<String, dynamic>>> registrations;
  final amount = TextEditingController(text: '100');
  final phone = TextEditingController();
  bool depositing = false;
  String? actionMessage;

  @override
  void initState() {
    super.initState();
    tabs = TabController(length: 4, vsync: this);
    reload();
  }

  void reload() {
    wallet = MonetizationService.instance.walletOverview();
    creator = MonetizationService.instance.creatorDashboard();
    rewards = MonetizationService.instance.rewardsHub();
    tournaments = MonetizationService.instance.tournaments();
    registrations = MonetizationService.instance.myRegistrations();
  }

  Future<void> refreshAll() async {
    setState(reload);
    await Future.wait([wallet, creator, rewards, tournaments, registrations]);
  }

  String kes(dynamic minor) {
    final value = (minor is num ? minor : num.tryParse('$minor') ?? 0) / 100;
    return 'KES ${value.toStringAsFixed(2)}';
  }

  Future<void> deposit() async {
    final value = int.tryParse(amount.text.trim());
    if (value == null || value < 1 || value > 150000) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a whole amount from KES 1 to KES 150,000.')));
      return;
    }
    if (phone.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter your mobile money phone number.')));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm deposit'),
        content: Text('Add KES $value to your Videogram wallet using ${phone.text.trim()}?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() { depositing = true; actionMessage = null; });
    try {
      final result = await MonetizationService.instance.deposit(amountKes: value, phone: phone.text);
      if (!mounted) return;
      final transactionId = result['transactionId']?.toString();
      String status = (result['status']?.toString() ?? 'pending').toLowerCase();

      // Keep the screen in a visibly active state while the customer approves the STK prompt.
      setState(() {
        actionMessage = result['customerMessage']?.toString()
          ?? 'Payment request sent. Approve it on your phone to complete the deposit.';
      });

      var waitingDialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => _SecureTransactionWaitingDialog(amountKes: value),
      ).then((_) => waitingDialogOpen = false);

      if (transactionId != null && transactionId.isNotEmpty) {
        // Payment status comes only from the authenticated server-side gateway verification.
        for (var attempt = 0; attempt < 18 && status == 'pending'; attempt++) {
          await Future.delayed(const Duration(seconds: 4));
          if (!mounted) return;
          try {
            final verified = await MonetizationService.instance.verifyTransactionStatus(transactionId);
            status = (verified['status']?.toString() ?? 'pending').toLowerCase();
          } catch (_) {
            // Temporary status-check failures must not be presented as a payment failure or success.
          }
        }
      }

      if (!mounted) return;
      if (waitingDialogOpen) Navigator.of(context).pop();
      setState(() { wallet = MonetizationService.instance.walletOverview(); });
      if (status == 'completed') {
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => _DepositCongratulationsDialog(amountKes: value),
        );
      } else if (status == 'failed' || status == 'timed_out' || status == 'cancelled') {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            icon: const Icon(Icons.error_outline_rounded, color: Colors.orangeAccent, size: 42),
            title: const Text('Deposit not completed'),
            content: const Text('The payment was not confirmed. No wallet credit was made. You can try again.'),
            actions: [FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('OK'))],
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Your payment is still being verified. Wallet balance updates after confirmation.')));
      }
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    } finally {
      if (mounted) setState(() => depositing = false);
    }
  }

  Future<void> enterCompetition(String id) async {
    try {
      final result = await MonetizationService.instance.enterCompetition(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result['alreadyEntered'] == true ? 'You have already entered.' : 'Entry submitted successfully.')));
      setState(() { rewards = MonetizationService.instance.rewardsHub(); creator = MonetizationService.instance.creatorDashboard(); });
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> register(Map<String, dynamic> tournament) async {
    try {
      await MonetizationService.instance.registerTournament(tournament);
      if (!mounted) return;
      setState(() { registrations = MonetizationService.instance.myRegistrations(); });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tournament['approval_required'] == true ? 'Registration submitted for approval.' : 'You are registered for this tournament.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Registration failed: ${error.toString().replaceFirst('Exception: ', '')}')));
    }
  }

  @override
  void dispose() {
    tabs.dispose(); amount.dispose(); phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Earn & Wallet'),
      actions: [IconButton(onPressed: refreshAll, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
      bottom: TabBar(controller: tabs, tabs: const [
        Tab(icon: Icon(Icons.account_balance_wallet_outlined), text: 'Wallet'),
        Tab(icon: Icon(Icons.stars_outlined), text: 'Creator'),
        Tab(icon: Icon(Icons.emoji_events_outlined), text: 'Tournaments'),
        Tab(icon: Icon(Icons.verified_outlined), text: 'Verified'),
      ]),
    ),
    body: TabBarView(controller: tabs, children: [
      _WalletTab(future: wallet, amount: amount, phone: phone, depositing: depositing, onDeposit: deposit, kes: kes),
      _CreatorTab(creator: creator, rewards: rewards, kes: kes, onEnter: enterCompetition),
      _TournamentTab(tournaments: tournaments, registrations: registrations, onRegister: register, kes: kes),
      const _VerifiedSubscriptionTab(),
    ]),
  );
}

class _WalletTab extends StatelessWidget {
  const _WalletTab({required this.future, required this.amount, required this.phone, required this.depositing, required this.onDeposit, required this.kes});
  final Future<Map<String, dynamic>> future;
  final TextEditingController amount;
  final TextEditingController phone;
  final bool depositing;
  final VoidCallback onDeposit;
  final String Function(dynamic) kes;

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: future,
    builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return _ErrorPanel(message: snapshot.error.toString());
      final data = snapshot.data ?? {};
      final w = Map<String, dynamic>.from(data['wallet'] ?? {});
      final providers = List<Map<String, dynamic>>.from(data['providers'] ?? []);
      final txs = List<Map<String, dynamic>>.from(data['transactions'] ?? []);
      final configured = providers.isNotEmpty && providers.first['configured'] == true && providers.first['walletEnabled'] == true;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(
          gradient: const LinearGradient(colors: [Color(0xFF8B2948), Color(0xFF35233F)]),
          borderRadius: BorderRadius.circular(20)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('AVAILABLE BALANCE', style: TextStyle(color: Colors.white70, letterSpacing: 1.2)),
            const SizedBox(height: 8),
            Text(kes(w['availableMinorUnits']), style: const TextStyle(fontSize: 32, fontWeight: FontWeight.bold)),
            const SizedBox(height: 14),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text('Pending: ${kes(w['pendingMinorUnits'])}'),
              Text('Held: ${kes(w['heldEscrowMinorUnits'])}'),
            ]),
          ]),
        ),
        const SizedBox(height: 18),
        Row(children: [
          const Expanded(child: Text('Add funds', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFFF3158).withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFFF3158).withValues(alpha: 0.24)),
            ),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.shield_outlined, size: 14, color: Color(0xFFFF7890)),
              SizedBox(width: 5),
              Text('Z3x Team', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            ]),
          ),
        ]),
        const SizedBox(height: 8),
        TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount (KES)', prefixText: 'KES ')),
        const SizedBox(height: 10),
        TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Mobile money phone number', hintText: '07XXXXXXXX or 2547XXXXXXXX')),
        const SizedBox(height: 12),
        FilledButton.icon(onPressed: depositing || !configured ? null : onDeposit,
          icon: depositing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.phone_android),
          label: Text(depositing ? 'Sending request...' : 'Pay securely')),
        if (!configured) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          providers.isEmpty ? 'Wallet payments are not enabled.' :
          'Wallet payments are not currently enabled. Contact Videogram support.',
          style: const TextStyle(color: Colors.orangeAccent))),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const EscrowScreen())),
          icon: const Icon(Icons.shield_outlined, color: Color(0xFFFF7890)),
          label: const Text('Escrow protection'),
        ),
        const Padding(padding: EdgeInsets.only(top: 5), child: Text(
          'Hold wallet funds securely for buyer–seller transactions until release or dispute resolution.',
          textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 11))),
        const SizedBox(height: 22),
        const Text('Recent transactions', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (txs.isEmpty) const Text('Your wallet transactions will appear here.', style: TextStyle(color: Colors.white60)),
        ...txs.take(20).map((tx) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(child: Icon(tx['direction'] == 'credit' ? Icons.south_west : Icons.north_east)),
          title: Text('${tx['type'] ?? 'Wallet transaction'}'.replaceAll('_', ' ')),
          subtitle: Text('${tx['status'] ?? 'pending'} • ${tx['reference'] ?? ''}'),
          trailing: Text(kes(tx['amountMinorUnits']), style: const TextStyle(fontWeight: FontWeight.w600)),
        )),
      ]);
    },
  );
}

class _CreatorTab extends StatelessWidget {
  const _CreatorTab({required this.creator, required this.rewards, required this.kes, required this.onEnter});
  final Future<Map<String, dynamic>> creator;
  final Future<Map<String, dynamic>> rewards;
  final String Function(dynamic) kes;
  final Future<void> Function(String) onEnter;

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async {},
    child: ListView(padding: const EdgeInsets.all(16), children: [
      FutureBuilder<Map<String, dynamic>>(future: creator, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const LinearProgressIndicator();
        if (snapshot.hasError) return _ErrorPanel(message: snapshot.error.toString());
        final data = snapshot.data ?? {};
        final profile = Map<String, dynamic>.from(data['profile'] ?? {});
        final w = Map<String, dynamic>.from(data['wallet'] ?? {});
        final eligible = profile['eligible'] == true || profile['monetizationStatus'] == 'eligible';
        return Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Creator dashboard', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text(eligible ? 'Monetization eligible' : 'Eligibility review', style: TextStyle(color: eligible ? Colors.greenAccent : Colors.orangeAccent)),
          const SizedBox(height: 12),
          Wrap(spacing: 22, runSpacing: 14, children: [
            _Metric(label: 'Valid views', value: '${profile['validViews30d'] ?? 0}'),
            _Metric(label: 'Videos', value: '${profile['originalVideos30d'] ?? 0}'),
            _Metric(label: 'Earnings', value: kes(w['availableMinorUnits'] ?? 0)),
          ]),
        ])));
      }),
      Card(child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
        Expanded(child: OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GiftStoreScreen())),
          icon: const Icon(Icons.card_giftcard_outlined), label: const Text('Gift store'))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CreatorWithdrawalScreen())),
          icon: const Icon(Icons.payments_outlined), label: const Text('Withdraw'))),
      ]))),
      const SizedBox(height: 12),
      const SizedBox(height: 12),
      FutureBuilder<Map<String, dynamic>>(future: rewards, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator()));
        if (snapshot.hasError) return _ErrorPanel(message: snapshot.error.toString());
        final data = snapshot.data ?? {};
        final competitions = List<Map<String, dynamic>>.from(data['competitions'] ?? []);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Card(child: Padding(padding: const EdgeInsets.all(16), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _Metric(label: 'Challenge points', value: '${data['myChallengePoints'] ?? 0}'),
            _Metric(label: 'Referral points', value: '${data['myReferralPoints'] ?? 0}'),
          ]))),
          const SizedBox(height: 12),
          const Text('Creator challenges', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          if (competitions.isEmpty) const Text('No active creator challenges right now.', style: TextStyle(color: Colors.white60)),
          ...competitions.map((comp) => Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(comp['title']?.toString() ?? 'Creator challenge', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            if ((comp['description'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 5), child: Text(comp['description'].toString())),
            const SizedBox(height: 8),
            Text('Status: ${comp['status'] ?? 'active'} • ${comp['cadence'] ?? 'challenge'}', style: const TextStyle(color: Colors.white60)),
            Align(alignment: Alignment.centerRight, child: FilledButton.tonal(onPressed: comp['status'] == 'active' ? () => onEnter(comp['compId'].toString()) : null, child: const Text('Enter challenge'))),
          ])))),
        ]);
      }),
    ]),
  );
}

class _TournamentTab extends StatefulWidget {
  const _TournamentTab({required this.tournaments, required this.registrations, required this.onRegister, required this.kes});
  final Future<List<Map<String, dynamic>>> tournaments;
  final Future<List<Map<String, dynamic>>> registrations;
  final Future<void> Function(Map<String, dynamic>) onRegister;
  final String Function(dynamic) kes;
  @override
  State<_TournamentTab> createState() => _TournamentTabState();
}
class _TournamentTabState extends State<_TournamentTab> {
  late Future<List<Map<String, dynamic>>> tournaments;
  @override
  void initState() { super.initState(); tournaments = widget.tournaments; }
  Future<void> refresh() async {
    final next = MonetizationService.instance.tournaments();
    setState(() => tournaments = next);
    await next;
  }
  Future<void> hostChallenge() async {
    final title = TextEditingController();
    final category = TextEditingController(text: 'Reels & Video');
    final description = TextEditingController();
    final rules = TextEditingController();
    final participants = TextEditingController(text: '32');
    final formKey = GlobalKey<FormState>();
    final submit = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: const Text('Host a challenge'),
      content: SingleChildScrollView(child: Form(key: formKey, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextFormField(controller: title, decoration: const InputDecoration(labelText: 'Challenge title'), validator: (v) => (v ?? '').trim().length < 4 ? 'Enter at least 4 characters' : null),
        TextFormField(controller: category, decoration: const InputDecoration(labelText: 'Category')),
        TextFormField(controller: description, maxLines: 3, decoration: const InputDecoration(labelText: 'Description'), validator: (v) => (v ?? '').trim().isEmpty ? 'Add a short description' : null),
        TextFormField(controller: rules, maxLines: 3, decoration: const InputDecoration(labelText: 'Rules')),
        TextFormField(controller: participants, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Maximum participants (2–256)'), validator: (v) { final n = int.tryParse((v ?? '').trim()); return n == null || n < 2 || n > 256 ? 'Choose between 2 and 256' : null; }),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Cancel')),
        FilledButton(onPressed: () { if (formKey.currentState!.validate()) Navigator.pop(dialog, true); }, child: const Text('Submit for review'))]));
    if (submit != true || !mounted) { title.dispose(); category.dispose(); description.dispose(); rules.dispose(); participants.dispose(); return; }
    try {
      final uid = Supabase.instance.client.auth.currentUser!.id;
      final profile = await Supabase.instance.client.from('profiles').select('username,full_name').eq('id', uid).single();
      final now = DateTime.now().toUtc();
      final startAt = now.add(const Duration(days: 2));
      final endAt = startAt.add(const Duration(days: 1));
      await Supabase.instance.client.from('tournaments').insert({
        'id': 'hosted_' + DateTime.now().microsecondsSinceEpoch.toString(),
        'title': title.text.trim(),
        'description': description.text.trim(),
        'game_title': category.text.trim().isEmpty ? 'Community Challenge' : category.text.trim(),
        'format': 'round_robin',
        'rules': rules.text.trim(),
        'entry_requirements': 'Public Videogram account; free entry.',
        'status': 'draft',
        'organizer_uid': uid,
        'organizer_name': (profile['full_name']?.toString().trim().isNotEmpty == true ? profile['full_name'].toString() : profile['username'].toString()),
        'max_participants': int.parse(participants.text.trim()),
        'min_participants': 2,
        'approval_required': false,
        'registration_deadline': startAt.subtract(const Duration(days: 1)).toIso8601String(),
        'starts_at': startAt.toIso8601String(),
        'ends_at': endAt.toIso8601String(),
        'prize_summary': 'Videogram community challenge trophy',
        'entry_fee_minor_units': 0,
        'is_cash_prize': false,
      });
      await refresh();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Challenge submitted. It will appear publicly after moderation approval.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not submit challenge: ' + error.toString().replaceFirst('Exception: ', ''))));
    } finally { title.dispose(); category.dispose(); description.dispose(); rules.dispose(); participants.dispose(); }
  }
  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: refresh,
    child: FutureBuilder<List<Map<String, dynamic>>>(future: tournaments, builder: (context, snapshot) {
      if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
      if (snapshot.hasError) return _ErrorPanel(message: snapshot.error.toString());
      final items = snapshot.data ?? [];
      return FutureBuilder<List<Map<String, dynamic>>>(future: widget.registrations, builder: (context, regSnapshot) {
        final registered = <String, String>{};
        for (final r in regSnapshot.data ?? <Map<String, dynamic>>[]) { registered[r['tournament_id'].toString()] = r['status'].toString(); }
        return ListView(padding: const EdgeInsets.all(12), children: [
          Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF33234D), Color(0xFF18243A)]), borderRadius: BorderRadius.circular(18)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Tournaments & Challenges', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 5), const Text('Join community competitions or host a free challenge.', style: TextStyle(color: Colors.white70)),
              const SizedBox(height: 12), FilledButton.icon(onPressed: hostChallenge, icon: const Icon(Icons.add_circle_outline), label: const Text('Host a challenge')),
            ])),
          const SizedBox(height: 10),
          if (items.isEmpty) const Padding(padding: EdgeInsets.all(28), child: Center(child: Text('No tournaments are available yet. You can submit a community challenge above.'))),
          ...items.map((t) {
            final id = t['id'].toString(); final reg = registered[id];
            final fee = (t['entry_fee_minor_units'] as num?)?.toInt() ?? 0;
            final deadline = t['registration_deadline']?.toString();
            final draft = t['status'] == 'draft';
            return Card(margin: const EdgeInsets.only(bottom: 12), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [const Icon(Icons.emoji_events, color: Color(0xFFFFC857)), const SizedBox(width: 8), Expanded(child: Text(t['title']?.toString() ?? 'Tournament', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)))]),
              const SizedBox(height: 6), Text((t['game_title'] ?? 'Game').toString() + ' • ' + (t['format'] ?? 'Tournament').toString()),
              if ((t['description'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(t['description'].toString())),
              const SizedBox(height: 10),
              Wrap(spacing: 14, runSpacing: 8, children: [Text('Entry: ' + (fee == 0 ? 'Free' : widget.kes(fee))), Text('Players: up to ' + (t['max_participants'] ?? 0).toString()), Text('Prize: ' + (t['prize_summary'] ?? 'TBA').toString())]),
              if (deadline != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Registration deadline: ' + deadline.substring(0, deadline.length > 16 ? 16 : deadline.length), style: const TextStyle(color: Colors.white60))),
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerRight, child: draft
                ? const Chip(avatar: Icon(Icons.hourglass_top, size: 16), label: Text('Awaiting review'))
                : reg != null ? Chip(label: Text(reg == 'approved' ? 'Registered' : reg))
                : fee > 0 ? const Chip(avatar: Icon(Icons.lock_outline, size: 16), label: Text('Paid entry unavailable'))
                : FilledButton.tonal(onPressed: () => widget.onRegister(t), child: Text(t['approval_required'] == true ? 'Request to join' : 'Join tournament'))),
            ])));
          }),
        ]);
      });
    }),
  );
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(value, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
    Text(label, style: const TextStyle(color: Colors.white60, fontSize: 12)),
  ]);
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(
    'Could not load this section. Pull to refresh or try again.\n$message',
    textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70))));
}

class _SecureTransactionWaitingDialog extends StatefulWidget {
  const _SecureTransactionWaitingDialog({required this.amountKes});
  final int amountKes;
  @override
  State<_SecureTransactionWaitingDialog> createState() => _SecureTransactionWaitingDialogState();
}

class _SecureTransactionWaitingDialogState extends State<_SecureTransactionWaitingDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController pulse = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 1300))..repeat(reverse: true);
  late final Animation<double> glow = Tween<double>(begin: .72, end: 1.0).animate(
    CurvedAnimation(parent: pulse, curve: Curves.easeInOut));
  @override
  void dispose() { pulse.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: const Color(0xFF171A23),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
    child: Padding(padding: const EdgeInsets.all(24), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        ScaleTransition(scale: glow, child: Container(
          width: 86, height: 86,
          decoration: BoxDecoration(shape: BoxShape.circle,
            color: const Color(0xFFFF3158).withValues(alpha: .12),
            border: Border.all(color: const Color(0xFFFF7890), width: 1.6)),
          child: const Icon(Icons.shield_rounded, size: 46, color: Color(0xFFFF7890)))),
        const SizedBox(height: 18),
        const Text('Your transaction is protected',
          textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        Text('KES ${widget.amountKes} • Wallet deposit',
          textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFFF7890), fontWeight: FontWeight.w700)),
        const SizedBox(height: 14),
        const Text('Waiting for payment confirmation in real time. Please approve the STK prompt on your phone.',
          textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, height: 1.45)),
        const SizedBox(height: 18),
        const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2.2, color: Color(0xFFFF7890))),
          SizedBox(width: 10), Flexible(child: Text('Awaiting secure callback…', style: TextStyle(fontWeight: FontWeight.w600))),
        ]),
        const SizedBox(height: 18),
        Container(width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(color: const Color(0xFF10131A), borderRadius: BorderRadius.circular(12)),
          child: const Column(children: [
            Icon(Icons.verified_user_outlined, color: Color(0xFFFF7890), size: 18),
            SizedBox(height: 4),
            Text('Secured by Z3x Team', style: TextStyle(fontWeight: FontWeight.w700)),
            Text('Development & Maintenance', style: TextStyle(color: Colors.white54, fontSize: 11)),
          ])),
        const SizedBox(height: 14),
        TextButton(onPressed: () => Navigator.of(context).pop(),
          child: const Text('Minimize • keep checking')),
      ],
    )),
  );
}

class _DepositCongratulationsDialog extends StatefulWidget {
  const _DepositCongratulationsDialog({required this.amountKes});
  final int amountKes;
  @override
  State<_DepositCongratulationsDialog> createState() => _DepositCongratulationsDialogState();
}

class _DepositCongratulationsDialogState extends State<_DepositCongratulationsDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController controller = AnimationController(
    vsync: this, duration: const Duration(milliseconds: 900))..forward();
  late final Animation<double> scale = CurvedAnimation(
    parent: controller, curve: Curves.elasticOut);
  late final Animation<double> fade = CurvedAnimation(
    parent: controller, curve: Curves.easeOut);

  @override
  void dispose() { controller.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) => Dialog(
    backgroundColor: const Color(0xFF171A23),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
      child: FadeTransition(
        opacity: fade,
        child: ScaleTransition(
          scale: scale,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.celebration_rounded, color: Color(0xFFFF3158), size: 66),
            const SizedBox(height: 12),
            const Text('Congratulations!',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            Text('KES ${widget.amountKes} deposit confirmed',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, color: Color(0xFFFF7890), fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            const Text('Your Videogram wallet has been credited successfully.',
              textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 22),
            SizedBox(width: double.infinity, child: FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Awesome!'))),
          ]),
        ),
      ),
    ),
  );
}
class _VerifiedSubscriptionTab extends StatefulWidget {
  const _VerifiedSubscriptionTab();
  @override
  State<_VerifiedSubscriptionTab> createState() => _VerifiedSubscriptionTabState();
}
class _VerifiedSubscriptionTabState extends State<_VerifiedSubscriptionTab> {
  late Future<Map<String, dynamic>> wallet;
  late Future<List<Map<String, dynamic>>> subscriptions;
  bool busy = false;
  @override
  void initState() { super.initState(); refresh(); }
  void refresh() { wallet = MonetizationService.instance.walletOverview(); subscriptions = MonetizationService.instance.verifiedSubscriptions(); }
  String money(dynamic minor) => 'KES ' + ((minor is num ? minor : num.tryParse(minor.toString()) ?? 0) / 100).toStringAsFixed(2);
  Future<void> purchase(String tierKey, String label, int price) async {
    final accepted = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: Text('Subscribe to ' + label + '?'),
      content: Text('KES ' + price.toString() + ' will be deducted from your Videogram wallet. Your badge remains pending until identity review is approved.'),
      actions: [TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Confirm purchase'))]));
    if (accepted != true || !mounted) return;
    setState(() => busy = true);
    try {
      final balanceData = await MonetizationService.instance.walletOverview();
      final walletData = Map<String, dynamic>.from(balanceData['wallet'] ?? {});
      final availableMinor = (walletData['availableMinorUnits'] as num?)?.toInt() ?? 0;
      if (availableMinor < price * 100) {
        final phoneController = TextEditingController();
        final phoneNumber = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text('Recharge KES $price to continue'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Your wallet balance is not enough. We will request an exact KES $price recharge for $label, then continue automatically after payment is confirmed. You do not need to top up manually.'),
              const SizedBox(height: 14),
              TextField(controller: phoneController, keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Mobile money phone number', hintText: '07XXXXXXXX or 2547XXXXXXXX')),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
              FilledButton(onPressed: () {
                if (phoneController.text.trim().isNotEmpty) Navigator.pop(dialogContext, phoneController.text.trim());
              }, child: const Text('Recharge & continue')),
            ],
          ),
        );
        if (phoneNumber == null || phoneNumber.trim().isEmpty) return;
        final payment = await MonetizationService.instance.deposit(amountKes: price, phone: phoneNumber);
        final txId = payment['transactionId']?.toString();
        var status = (payment['status']?.toString() ?? 'pending').toLowerCase();
        if (txId == null || txId.isEmpty) throw Exception('Payment request could not be tracked. Please check your wallet before retrying.');
        await showDialog<void>(context: context, barrierDismissible: false, builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.phone_android_rounded, size: 42),
          title: const Text('Approve recharge on your phone'),
          content: Text('A payment request for exactly KES $price has been sent. Enter your mobile money PIN; Videogram will continue to $label once payment is verified.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('I understand'))]));
        for (var attempt = 0; attempt < 18 && status == 'pending'; attempt++) {
          await Future.delayed(const Duration(seconds: 4));
          if (!mounted) return;
          try {
            final verified = await MonetizationService.instance.verifyTransactionStatus(txId);
            status = (verified['status']?.toString() ?? 'pending').toLowerCase();
          } catch (_) { /* keep checking while payment is awaiting gateway confirmation */ }
        }
        if (status != 'completed') {
          throw Exception(status == 'failed' || status == 'cancelled' || status == 'timed_out'
            ? 'Recharge was not confirmed. No subscription was purchased.'
            : 'Recharge is still being verified. Your subscription has not yet been purchased; check wallet status before retrying.');
        }
      }
      final result = await MonetizationService.instance.purchaseVerifiedSubscription(tierKey);
      if (!mounted) return;
      setState(refresh);
      await showDialog<void>(context: context, builder: (dialog) => AlertDialog(
        icon: const Icon(Icons.hourglass_top_rounded, color: Colors.lightBlueAccent, size: 44),
        title: const Text('Verification review started'),
        content: Text(result['message']?.toString() ?? 'Your subscription is pending identity review.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(dialog), child: const Text('Great'))]));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    } finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: () async { setState(refresh); await Future.wait([wallet, subscriptions]); },
    child: ListView(padding: const EdgeInsets.all(16), children: [
      Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF173B68), Color(0xFF272144)]), borderRadius: BorderRadius.circular(22)),
        child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(Icons.verified_rounded, color: Color(0xFF60A5FA), size: 34), SizedBox(width: 10),
            Text('Videogram Verified', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold))]),
          SizedBox(height: 10), Text('Build trust with a reviewed identity badge and unlock exclusive creator perks.'),
          SizedBox(height: 10), Text('Developed & maintained by Z3x Team', style: TextStyle(color: Colors.white60, fontSize: 12))])),
      const SizedBox(height: 14),
      FutureBuilder<Map<String, dynamic>>(future: wallet, builder: (context, snapshot) {
        final data = Map<String, dynamic>.from(snapshot.data ?? {}); final w = Map<String, dynamic>.from(data['wallet'] ?? {});
        return Card(child: ListTile(leading: const Icon(Icons.account_balance_wallet_outlined), title: const Text('Wallet balance'),
          trailing: Text(money(w['availableMinorUnits']), style: const TextStyle(fontWeight: FontWeight.bold))));
      }),
      const SizedBox(height: 10),
      _tierCard('verified_basic','Verified Basic',134,'Blue verification badge after review','Profile badge • trust indicators • basic profile effects'),
      _tierCard('verified_plus','Verified Plus',399,'More ways to stand out','Basic benefits • premium profile styling • creator insights'),
      _tierCard('verified_pro','Verified Pro',799,'A premium creator identity','Plus benefits • advanced profile effects • priority feature access'),
      const Card(child: Padding(padding: EdgeInsets.all(14), child: Text('Verification is not granted by payment alone. Your identity and account are reviewed; the badge is activated only after approval.',
        style: TextStyle(color: Colors.white70, fontSize: 12)))),
      const SizedBox(height: 14), const Text('Your verification status', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      FutureBuilder<List<Map<String, dynamic>>>(future: subscriptions, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()));
        if (snapshot.hasError) return Text('Could not load status: ' + snapshot.error.toString());
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) return const ListTile(leading: Icon(Icons.info_outline), title: Text('No subscription yet'), subtitle: Text('Choose a tier above to begin identity review.'));
        return Column(children: rows.map((row) => Card(child: ListTile(
          leading: Icon(row['verification_status'] == 'approved' ? Icons.verified : Icons.pending_outlined,
            color: row['verification_status'] == 'approved' ? Colors.lightBlueAccent : Colors.orangeAccent),
          title: Text(row['tier_key'].toString().replaceAll('_',' ').toUpperCase()),
          subtitle: Text('Subscription: ' + row['status'].toString() + ' • Identity: ' + row['verification_status'].toString()),
          trailing: Text('KES ' + row['price_kes'].toString())))).toList());
      }),
    ]));
  Widget _tierCard(String key, String name, int price, String headline, String perks) => Card(
    margin: const EdgeInsets.only(bottom: 10), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)), Text(headline, style: const TextStyle(color: Colors.white70, fontSize: 12))])),
        Text('KES ' + price.toString(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF60A5FA)))]),
      const SizedBox(height: 8), Text(perks, style: const TextStyle(color: Colors.white60, fontSize: 12)), const SizedBox(height: 12),
      FilledButton(onPressed: busy ? null : () => purchase(key,name,price), child: Text(busy ? 'Processing…' : 'Subscribe'))])));
}
