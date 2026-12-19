import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AnnouncementsScreen extends StatefulWidget {
  const AnnouncementsScreen({super.key});
  @override
  State<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AnnouncementsScreenState extends State<AnnouncementsScreen> {
  static const officialId = 'ed78365d-e727-4040-943d-51fd51b37fbd';
  final client = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> announcements;
  bool publishing = false;

  bool get isOfficial => client.auth.currentUser?.id == officialId;

  @override
  void initState() {
    super.initState();
    announcements = loadAnnouncements();
  }

  Future<List<Map<String, dynamic>>> loadAnnouncements() async {
    final rows = await client.from('videogram_announcements')
      .select('id,title,body,media_url,published_at,created_at,profiles!videogram_announcements_author_id_fkey(username,full_name,verified_badge)')
      .eq('status', 'published')
      .order('published_at', ascending: false)
      .limit(40);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> refresh() async {
    final next = loadAnnouncements();
    setState(() => announcements = next);
    await next;
  }

  Future<void> compose() async {
    final title = TextEditingController();
    final body = TextEditingController();
    final form = GlobalKey<FormState>();
    final submit = await showDialog<bool>(context: context, builder: (dialogContext) =>
      AlertDialog(
        title: const Text('Publish a Videogram update'),
        content: Form(key: form, child: SingleChildScrollView(child: Column(
          mainAxisSize: MainAxisSize.min, children: [
            TextFormField(controller: title, maxLength: 120,
              decoration: const InputDecoration(labelText: 'Headline'),
              validator: (v) => (v ?? '').trim().length < 3 ? 'Add a short headline' : null),
            const SizedBox(height: 8),
            TextFormField(controller: body, maxLines: 6, maxLength: 5000,
              decoration: const InputDecoration(labelText: 'Announcement'),
              validator: (v) => (v ?? '').trim().length < 3 ? 'Add announcement details' : null),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton.icon(onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(dialogContext, true);
          }, icon: const Icon(Icons.campaign_rounded), label: const Text('Publish')),
        ],
      ));
    if (submit == true && mounted) {
      setState(() => publishing = true);
      try {
        await client.from('videogram_announcements').insert({
          'author_id': officialId,
          'title': title.text.trim(),
          'body': body.text.trim(),
          'status': 'published',
          'published_at': DateTime.now().toUtc().toIso8601String(),
        });
        if (mounted) {
          setState(() => announcements = loadAnnouncements());
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Update published to Videogram users.')));
        }
      } catch (error) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not publish update: ${error.toString().replaceFirst('Exception: ', '')}')));
      } finally {
        if (mounted) setState(() => publishing = false);
      }
    }
    title.dispose();
    body.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text("What's New"),
      actions: [IconButton(onPressed: refresh, icon: const Icon(Icons.refresh_rounded), tooltip: 'Refresh updates')]),
    floatingActionButton: isOfficial ? FloatingActionButton.extended(
      onPressed: publishing ? null : compose,
      icon: publishing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.campaign_rounded),
      label: Text(publishing ? 'Publishing…' : 'New update'),
    ) : null,
    body: RefreshIndicator(onRefresh: refresh, child: FutureBuilder<List<Map<String, dynamic>>>(
      future: announcements,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return ListView(children: const [
          SizedBox(height: 100), Center(child: Icon(Icons.cloud_off_rounded, size: 52, color: Color(0xFFFF7890))),
          SizedBox(height: 12), Center(child: Text('Could not load updates. Pull to retry.')),
        ]);
        final items = snapshot.data ?? [];
        if (items.isEmpty) return ListView(children: const [
          SizedBox(height: 90), Center(child: Icon(Icons.campaign_outlined, size: 58, color: Color(0xFFFF7890))),
          SizedBox(height: 14), Center(child: Text('No announcements yet', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
          SizedBox(height: 8), Center(child: Padding(padding: EdgeInsets.symmetric(horizontal: 32),
            child: Text('Official Videogram feature news and updates will appear here.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)))),
        ]);
        return ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 100), children: [
          Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF351626), Color(0xFF171A23)]),
            borderRadius: BorderRadius.circular(20), border: Border.all(color: const Color(0x55FF3158))),
            child: const Row(children: [
              Icon(Icons.verified_rounded, color: Color(0xFFFF7890), size: 30),
              SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Videogram Official', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                SizedBox(height: 3), Text('Feature releases • Platform news • Tips', style: TextStyle(color: Colors.white60, fontSize: 12)),
              ])),
            ]),
          ),
          const SizedBox(height: 14),
          ...items.map((item) => _AnnouncementCard(item: item)),
        ]);
      },
    )),
  );
}

class _AnnouncementCard extends StatelessWidget {
  const _AnnouncementCard({required this.item});
  final Map<String, dynamic> item;
  @override
  Widget build(BuildContext context) {
    final published = DateTime.tryParse(item['published_at']?.toString() ?? '');
    final stamp = published == null ? 'Just now' :
      '${published.toLocal().day.toString().padLeft(2, '0')}/${published.toLocal().month.toString().padLeft(2, '0')}/${published.toLocal().year}';
    return Card(margin: const EdgeInsets.only(bottom: 12), clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: () => showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: Text(item['title']?.toString() ?? 'Videogram update'),
        content: SingleChildScrollView(child: Text(item['body']?.toString() ?? '')),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Got it'))],
      )), child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.campaign_rounded, color: Color(0xFFFF7890), size: 20),
            const SizedBox(width: 8), const Text('OFFICIAL UPDATE', style: TextStyle(letterSpacing: 1.0, fontSize: 10, fontWeight: FontWeight.w800, color: Color(0xFFFF7890))),
            const Spacer(), Text(stamp, style: const TextStyle(color: Colors.white54, fontSize: 11)),
          ]),
          const SizedBox(height: 10),
          Text(item['title']?.toString() ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(item['body']?.toString() ?? '', maxLines: 4, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white70, height: 1.45)),
          const SizedBox(height: 10),
          const Row(children: [Text('Read announcement', style: TextStyle(color: Color(0xFFFF7890), fontWeight: FontWeight.w700)), SizedBox(width: 5), Icon(Icons.arrow_forward_rounded, size: 16, color: Color(0xFFFF7890))]),
        ],
      ))));
  }
}
