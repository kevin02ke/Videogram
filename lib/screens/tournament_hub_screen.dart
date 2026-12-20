import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'tournament_matches_screen.dart';
import 'tournament_result_review_screen.dart';

class TournamentHubScreen extends StatefulWidget {
  const TournamentHubScreen({super.key});
  @override
  State<TournamentHubScreen> createState() => _TournamentHubScreenState();
}

class _TournamentHubScreenState extends State<TournamentHubScreen> with SingleTickerProviderStateMixin {
  final supabase = Supabase.instance.client;
  late final TabController tabs;
  bool loading = true;
  bool busy = false;
  String? error;
  List<Map<String, dynamic>> tournaments = [];
  Set<String> joinedIds = {};
  @override
  void initState() { super.initState(); tabs = TabController(length: 2, vsync: this); load(); }
  @override
  void dispose() { tabs.dispose(); super.dispose(); }

  Future<void> load() async {
    setState(() { loading = true; error = null; });
    try {
      final uid = supabase.auth.currentUser?.id;
      if (uid == null) throw Exception('Sign in to view tournaments.');
      final rows = await supabase.from('tournaments').select().neq('status', 'cancelled').order('created_at', ascending: false);
      final regs = await supabase.from('tournament_registrations').select('tournament_id,status').eq('player_uid', uid);
      if (!mounted) return;
      setState(() {
        tournaments = List<Map<String, dynamic>>.from(rows);
        joinedIds = (regs as List).map((r) => r['tournament_id'].toString()).toSet();
      });
    } catch (_) {
      if (mounted) setState(() => error = 'Could not load tournaments. Check your connection and try again.');
    } finally { if (mounted) setState(() => loading = false); }
  }

  Future<void> join(Map<String, dynamic> t) async {
    if (busy) return;
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    setState(() => busy = true);
    try {
      final fee = (t['entry_fee_minor_units'] as num?)?.toInt() ?? 0;
      if (fee > 0 || t['is_cash_prize'] == true) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Paid entry or cash-prize tournaments are disabled until payment and compliance checks are approved.')));
        return;
      }
      final deadline = DateTime.tryParse(t['registration_deadline']?.toString() ?? '');
      if (deadline != null && deadline.isBefore(DateTime.now())) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Registration deadline has passed.')));
        return;
      }
      final approved = await supabase.from('tournament_registrations').select('id').eq('tournament_id', t['id']).eq('status', 'approved');
      if ((approved as List).length >= ((t['max_participants'] as num?)?.toInt() ?? 32)) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This tournament is full.')));
        return;
      }
      final profile = await supabase.from('profiles').select('username,full_name').eq('id', uid).maybeSingle();
      final approval = t['approval_required'] == true;
      await supabase.from('tournament_registrations').insert({
        'id': 'reg_${uid}_${t['id']}',
        'tournament_id': t['id'],
        'player_uid': uid,
        'username': profile?['username']?.toString() ?? '',
        'full_name': profile?['full_name']?.toString() ?? '',
        'status': approval ? 'pending' : 'approved',
      });
      if (mounted) {
        setState(() => joinedIds.add(t['id'].toString()));
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(approval ? 'Registration submitted for approval.' : 'You joined the tournament.')));
      }
      await load();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not join. You may already be registered or registration is closed.')));
    } finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> hostDraft() async {
    final title = TextEditingController();
    final rules = TextEditingController(text: 'Play fair. Submit match results and evidence when requested.');
    final max = TextEditingController(text: '32');
    String format = 'knockout';
    final result = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
      title: const Text('Host a tournament'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: title, decoration: const InputDecoration(labelText: 'Tournament name')),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(value: format, decoration: const InputDecoration(labelText: 'Format'),
          items: const [DropdownMenuItem(value: 'knockout', child: Text('Knockout')), DropdownMenuItem(value: 'round_robin', child: Text('League'))],
          onChanged: (v) => setDialog(() => format = v ?? 'knockout')),
        const SizedBox(height: 10),
        TextField(controller: max, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Maximum players (2–256)')),
        const SizedBox(height: 10),
        TextField(controller: rules, maxLines: 3, decoration: const InputDecoration(labelText: 'Rules')),
        const SizedBox(height: 8),
        const Text('Submissions start as drafts for moderation. No entry fee or cash prizes can be configured here.', style: TextStyle(color: Colors.white60, fontSize: 12)),
      ])),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Submit draft'))],
    )));
    if (result != true) { title.dispose(); rules.dispose(); max.dispose(); return; }
    final parsed = int.tryParse(max.text.trim());
    if (title.text.trim().isEmpty || parsed == null || parsed < 2 || parsed > 256) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a tournament name and a player limit between 2 and 256.')));
      title.dispose(); rules.dispose(); max.dispose(); return;
    }
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    setState(() => busy = true);
    try {
      final p = await supabase.from('profiles').select('username,full_name').eq('id', uid).maybeSingle();
      await supabase.from('tournaments').insert({
        'id': 'user_${uid}_${DateTime.now().millisecondsSinceEpoch}',
        'title': title.text.trim(),
        'description': '',
        'game_title': 'eFootball',
        'format': format,
        'rules': rules.text.trim(),
        'entry_requirements': '',
        'status': 'draft',
        'organizer_uid': uid,
        'organizer_name': p?['full_name']?.toString() ?? p?['username']?.toString() ?? 'Player',
        'max_participants': parsed,
        'min_participants': 2,
        'approval_required': false,
        'prize_summary': '',
        'entry_fee_minor_units': 0,
        'is_cash_prize': false,
      });
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Tournament draft sent for review.')));
      await load();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not submit draft. Please try again.')));
    } finally { if (mounted) setState(() => busy = false); title.dispose(); rules.dispose(); max.dispose(); }
  }

  bool isMine(Map<String, dynamic> t) => joinedIds.contains(t['id'].toString()) || t['organizer_uid'] == supabase.auth.currentUser?.id;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tournament Hub'), actions: [IconButton(tooltip: 'Review results (staff)', onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TournamentResultReviewScreen())), icon: const Icon(Icons.fact_check_outlined)), IconButton(onPressed: load, icon: const Icon(Icons.refresh))],
      bottom: TabBar(controller: tabs, tabs: const [Tab(text: 'Discover'), Tab(text: 'My tournaments')])),
    floatingActionButton: FloatingActionButton.extended(onPressed: busy ? null : hostDraft, icon: const Icon(Icons.sports_esports), label: const Text('Host a tournament')),
    body: loading ? const Center(child: CircularProgressIndicator()) : error != null
      ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [Text(error!, textAlign: TextAlign.center), const SizedBox(height: 12), FilledButton(onPressed: load, child: const Text('Retry'))])))
      : TabBarView(controller: tabs, children: [
        _list(tournaments.where((t) => t['status'] != 'draft').toList(), ownOnly: false),
        _list(tournaments.where(isMine).toList(), ownOnly: true),
      ]),
  );

  Widget _list(List<Map<String, dynamic>> rows, {required bool ownOnly}) {
    if (rows.isEmpty) return Center(child: Text(ownOnly ? 'Your tournaments will appear here.' : 'No tournaments are currently published.'));
    return RefreshIndicator(onRefresh: load, child: ListView.separated(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      itemCount: rows.length, separatorBuilder: (_, __) => const SizedBox(height: 12), itemBuilder: (context, i) {
        final t = rows[i];
        final id = t['id'].toString();
        final joined = joinedIds.contains(id);
        final status = t['status']?.toString() ?? 'upcoming';
        final isOrganizer = t['organizer_uid'] == supabase.auth.currentUser?.id;
        final closed = ['completed','closed','cancelled','paused'].contains(status);
        final fee = (t['entry_fee_minor_units'] as num?)?.toInt() ?? 0;
        return Container(decoration: BoxDecoration(color: const Color(0xFF171A24), borderRadius: BorderRadius.circular(18), border: Border.all(color: const Color(0xFF2A2D39))),
          padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), decoration: BoxDecoration(color: const Color(0xFF292C39), borderRadius: BorderRadius.circular(30)), child: Text(status.toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800))),
              const Spacer(), const Icon(Icons.sports_esports, color: Color(0xFFFF3158)),]),
            const SizedBox(height: 10),
            Text(t['title']?.toString() ?? 'Tournament', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 5),
            Text('${t['game_title'] ?? 'eFootball'} · ${t['format'] == 'knockout' ? 'Knockout' : 'League'} · Max ${t['max_participants'] ?? 32} players', style: const TextStyle(color: Colors.white60, fontSize: 12)),
            if ((t['description'] ?? '').toString().trim().isNotEmpty) ...[const SizedBox(height: 8), Text(t['description'].toString())],
            if ((t['rules'] ?? '').toString().trim().isNotEmpty) ...[const SizedBox(height: 8), Text('Rules: ${t['rules']}', maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))],
            const SizedBox(height: 10),
            Wrap(spacing: 14, runSpacing: 8, children: [
              if (t['starts_at'] != null) _meta(Icons.event, DateTime.tryParse(t['starts_at'].toString())?.toLocal().toString().substring(0,16) ?? 'Scheduled'),
              _meta(Icons.person_outline, t['organizer_name']?.toString().isNotEmpty == true ? t['organizer_name'].toString() : 'Organizer'),
              _meta(Icons.payments_outlined, fee == 0 ? 'Free entry' : 'Paid entry'),
            ]),
            const SizedBox(height: 12),
            if (status != 'draft') SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => TournamentMatchesScreen(tournament: t))),
              icon: const Icon(Icons.leaderboard_outlined), label: const Text('Fixtures & standings'))),
            if (isOrganizer) const Text('Your draft / event', style: TextStyle(color: Colors.white60, fontSize: 12))
            else if (joined) const Text('Registration submitted / joined', style: TextStyle(color: Colors.lightGreenAccent, fontWeight: FontWeight.w700))
            else if (!closed && status != 'draft') SizedBox(width: double.infinity, child: FilledButton(
              onPressed: busy || fee > 0 || t['is_cash_prize'] == true ? null : () => join(t),
              child: Text(fee > 0 || t['is_cash_prize'] == true ? 'Paid entry unavailable' : t['approval_required'] == true ? 'Request to join' : 'Join tournament'))),
          ]));
      }));
  }
  Widget _meta(IconData icon, String label) => Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon, size: 15, color: Colors.white54), const SizedBox(width: 5), Text(label, style: const TextStyle(color: Colors.white60, fontSize: 12))]);
}
