import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/media_service.dart';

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
    var shareToStory = true;
    final submit = await showDialog<bool>(context: context, builder: (dialogContext) =>
      StatefulBuilder(builder: (dialogContext, setDialogState) => AlertDialog(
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
            const SizedBox(height: 8),
            CheckboxListTile(
              value: shareToStory, dense: true, contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Also share to Status'),
              subtitle: const Text('Publish a public Videogram Updates story for 24 hours.'),
              onChanged: (value) => setDialogState(() => shareToStory = value ?? false),
            ),
          ],
        ))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton.icon(onPressed: () {
            if (form.currentState!.validate()) Navigator.pop(dialogContext, true);
          }, icon: const Icon(Icons.campaign_rounded), label: const Text('Publish')),
        ],
      )));
    if (submit == true && mounted) {
      setState(() => publishing = true);
      try {
        final headline = title.text.trim();
        final announcementBody = body.text.trim();
        await client.from('videogram_announcements').insert({
          'author_id': officialId,
          'title': headline,
          'body': announcementBody,
          'status': 'published',
          'published_at': DateTime.now().toUtc().toIso8601String(),
        });
        if (shareToStory) {
          try {
            await _publishAnnouncementStory(headline, announcementBody);
          } catch (storyError) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Update published, but its Status story failed: ${storyError.toString().replaceFirst('Exception: ', '')}')));
          }
        }
        if (mounted) {
          setState(() => announcements = loadAnnouncements());
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
            shareToStory ? 'Update published and shared to Status.' : 'Update published to Videogram users.')));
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

  Future<void> _publishAnnouncementStory(String headline, String announcementBody) async {
    const width = 1080.0;
    const height = 1920.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, width, height));
    final background = Paint()..shader = ui.Gradient.linear(
      const Offset(0, 0), const Offset(width, height),
      const [Color(0xFF080A12), Color(0xFF301426), Color(0xFF111421)]);
    canvas.drawRect(const Rect.fromLTWH(0, 0, width, height), background);
    canvas.drawCircle(const Offset(850, 300), 260, Paint()..color = const Color(0x22FF3158));
    canvas.drawCircle(const Offset(180, 1550), 320, Paint()..color = const Color(0x18B500EF));
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(64, 90, 952, 1740), const Radius.circular(72)),
      Paint()..color = const Color(0x22FFFFFF)..style = PaintingStyle.stroke..strokeWidth = 3);

    canvas.drawCircle(const Offset(540, 270), 92, Paint()..color = const Color(0xFFFF3158));
    final play = Path()..moveTo(510, 218)..lineTo(510, 322)..lineTo(600, 270)..close();
    canvas.drawPath(play, Paint()..color = Colors.white);

    void drawText(String text, double top, double fontSize, Color color,
        {FontWeight weight = FontWeight.w600, int maxLines = 4}) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: TextStyle(fontFamily: 'sans-serif',
          fontSize: fontSize, color: color, fontWeight: weight, height: 1.25)),
        textDirection: TextDirection.ltr, textAlign: TextAlign.center,
        maxLines: maxLines, ellipsis: '…');
      painter.layout(maxWidth: 900);
      painter.paint(canvas, Offset((width - painter.width) / 2, top));
    }

    drawText('VIDEOGRAM OFFICIAL  •  WHAT’S NEW', 410, 30, const Color(0xFFFF9BB3), weight: FontWeight.w800, maxLines: 1);
    drawText(headline, 535, 76, Colors.white, weight: FontWeight.w900, maxLines: 4);
    drawText(announcementBody, 880, 42, const Color(0xFFE4E5ED), weight: FontWeight.w500, maxLines: 10);
    drawText('NEW FEATURE  •  TAP TO EXPLORE IN VIDEOGRAM', 1510, 30, const Color(0xFFFF7890), weight: FontWeight.w800, maxLines: 2);
    drawText('Videogram  |  Developed & maintained by Z3x Team', 1650, 24, const Color(0xFFB9BAC6), weight: FontWeight.w600, maxLines: 2);

    final picture = recorder.endRecording();
    final image = await picture.toImage(width.toInt(), height.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData == null) throw Exception('Could not render announcement story.');
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/videogram_update_${DateTime.now().microsecondsSinceEpoch}.png');
    await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    try {
      await MediaService.instance.createStory(
        file: XFile(file.path), video: false,
        caption: 'Videogram Official • $headline', audience: 'public');
    } finally {
      try { await file.delete(); } catch (_) {}
    }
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
