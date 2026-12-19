import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/media_service.dart';
import 'close_friends_screen.dart';
import 'package:video_player/video_player.dart';

class StoryComposerScreen extends StatefulWidget {
  const StoryComposerScreen({super.key});
  @override
  State<StoryComposerScreen> createState() => _StoryComposerScreenState();
}
class _StoryComposerScreenState extends State<StoryComposerScreen> {
  final picker = ImagePicker();
  final caption = TextEditingController();
  XFile? file;
  bool video = false;
  bool busy = false;
  String audience = 'followers';
  String? error;

  @override
  void dispose() { caption.dispose(); super.dispose(); }

  Future<void> choose({required bool asVideo}) async {
    final selected = asVideo
      ? await picker.pickVideo(source: ImageSource.gallery, maxDuration: const Duration(seconds: 60))
      : await picker.pickImage(source: ImageSource.gallery, imageQuality: 88);
    if (selected != null && mounted) setState(() { file = selected; video = asVideo; error = null; });
  }

  Future<void> publish() async {
    if (file == null || busy) return;
    setState(() { busy = true; error = null; });
    try {
      await MediaService.instance.createStory(file: file!, video: video,
        caption: caption.text, audience: audience);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = 'Could not publish story. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Create story')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      Container(height: 250, decoration: BoxDecoration(
        color: const Color(0xFF171B25), borderRadius: BorderRadius.circular(18)),
        child: file == null
          ? const Center(child: Icon(Icons.add_photo_alternate_outlined, size: 64, color: Colors.white54))
          : Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(video ? Icons.video_file_outlined : Icons.image_outlined, size: 58),
              const SizedBox(height: 10),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 18),
                child: Text(file!.name, textAlign: TextAlign.center, maxLines: 2,
                  overflow: TextOverflow.ellipsis)),
              const SizedBox(height: 6), const Text('Selected for your story'),
            ]))),
      const SizedBox(height: 14),
      Row(children: [
        Expanded(child: OutlinedButton.icon(onPressed: busy ? null : () => choose(asVideo: false),
          icon: const Icon(Icons.photo_outlined), label: const Text('Choose photo'))),
        const SizedBox(width: 10),
        Expanded(child: OutlinedButton.icon(onPressed: busy ? null : () => choose(asVideo: true),
          icon: const Icon(Icons.video_library_outlined), label: const Text('Choose video'))),
      ]),
      const SizedBox(height: 14),
      TextField(controller: caption, maxLength: 300, decoration: const InputDecoration(
        labelText: 'Caption (optional)', prefixIcon: Icon(Icons.edit_outlined))),
      const SizedBox(height: 8),
      DropdownButtonFormField<String>(
        value: audience,
        decoration: const InputDecoration(labelText: 'Who can view this story'),
        items: const [
          DropdownMenuItem(value: 'public', child: Text('Everyone')),
          DropdownMenuItem(value: 'followers', child: Text('Followers')),
          DropdownMenuItem(value: 'close_friends', child: Text('Close friends')),
        ],
        onChanged: busy ? null : (value) => setState(() => audience = value ?? 'followers'),
      ),
      if (audience == 'close_friends') ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(onPressed: busy ? null : () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const CloseFriendsScreen())),
          icon: const Icon(Icons.people_outline), label: const Text('Manage close friends')),
      ],
      const SizedBox(height: 12),
      const Text('Stories disappear automatically after 24 hours.',
        style: TextStyle(color: Colors.white60)),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12),
        child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
      const SizedBox(height: 18),
      FilledButton(onPressed: file == null || busy ? null : publish,
        child: busy ? const SizedBox(height: 20, width: 20,
          child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Share story')),
    ]),
  );
}

class StoryTray extends StatefulWidget {
  const StoryTray({super.key, this.onChanged});
  final VoidCallback? onChanged;
  @override
  State<StoryTray> createState() => _StoryTrayState();
}
class _StoryTrayState extends State<StoryTray> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() { super.initState(); future = MediaService.instance.loadStories(); }

  Future<void> reload() async {
    final next = MediaService.instance.loadStories();
    setState(() => future = next);
    await next;
  }

  Future<void> compose() async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const StoryComposerScreen()));
    if (result == true && mounted) {
      await reload();
      widget.onChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(height: 116, child:
    FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        final stories = snapshot.data ?? [];
        final grouped = <String, List<Map<String, dynamic>>>{};
        for (final story in stories) {
          grouped.putIfAbsent(story['author_id'].toString(), () => []).add(story);
        }
        final ownId = MediaService.instance.userId;
        final own = grouped.remove(ownId);
        final entries = <MapEntry<String, List<Map<String, dynamic>>>>[];
        if (own != null) entries.add(MapEntry(ownId, own));
        entries.addAll(grouped.entries);
        return ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12),
          children: [
            _StoryBubble(label: 'Add story', imageUrl: null, add: true, onTap: compose),
            ...entries.map((entry) {
              final first = entry.value.last;
              final isOwn = entry.key == ownId;
              final official = first['author_full_name']?.toString() == 'Videogram Official';
              return _StoryBubble(
                label: isOwn ? 'Your story' : official ? 'Videogram Updates' : (first['author_username']?.toString() ?? 'Creator'),
                imageUrl: first['author_photo_url']?.toString(),
                official: official,
                onTap: () async {
                  await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => StoryViewerScreen(stories: entry.value)));
                  if (mounted) reload();
                },
              );
            }),
            if (snapshot.hasError)
              Center(child: IconButton(onPressed: reload, icon: const Icon(Icons.refresh))),
          ],
        );
      },
    ),
  );
}

class _StoryBubble extends StatelessWidget {
  const _StoryBubble({required this.label, required this.imageUrl,
    required this.onTap, this.add = false, this.official = false});
  final String label;
  final String? imageUrl;
  final VoidCallback onTap;
  final bool add;
  final bool official;
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: SizedBox(width: 78, child: Column(children: [
      Stack(children: [
        Container(width: 66, height: 66, padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(shape: BoxShape.circle,
            border: Border.all(color: add ? Colors.white24 : official ? const Color(0xFFB500EF) : const Color(0xFFFF3158), width: official ? 3 : 2)),
          child: CircleAvatar(
            backgroundImage: imageUrl != null ? NetworkImage(imageUrl!) : null,
            child: imageUrl == null ? const Icon(Icons.person_outline) : null)),
        if (add) const Positioned(right: 0, bottom: 0,
          child: CircleAvatar(radius: 12, backgroundColor: Color(0xFFFF3158),
            child: Icon(Icons.add, size: 17, color: Colors.white))),
      ]),
      const SizedBox(height: 6),
      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11)),
    ])),
  );
}

class StoryViewerScreen extends StatefulWidget {
  const StoryViewerScreen({super.key, required this.stories});
  final List<Map<String, dynamic>> stories;
  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}
class _StoryViewerScreenState extends State<StoryViewerScreen> {
  int index = 0;
  bool busy = false;
  Map<String, dynamic> get current => widget.stories[index];
  bool get isMine => current['author_id'] == MediaService.instance.userId;

  @override
  void initState() { super.initState(); _record(); }
  Future<void> _record() async {
    try { await MediaService.instance.recordStoryView(current['id'].toString(),
      current['author_id'].toString()); } catch (_) {}
  }
  void next() {
    if (index < widget.stories.length - 1) {
      setState(() => index++);
      _record();
    } else {
      Navigator.pop(context);
    }
  }
  void previous() {
    if (index > 0) {
      setState(() => index--);
      _record();
    }
  }

  Future<void> showViewers() async {
    final viewers = await MediaService.instance.loadStoryViewers(current['id'].toString());
    if (!mounted) return;
    showModalBottomSheet(context: context, builder: (_) => SafeArea(child: ListView(
      children: [
        const ListTile(title: Text('Story viewers')),
        ...viewers.map((viewer) {
          final profile = viewer['profiles'] as Map<String, dynamic>? ?? {};
          return ListTile(
            leading: const CircleAvatar(child: Icon(Icons.person_outline)),
            title: Text('@${profile['username'] ?? 'viewer'}'),
            subtitle: Text(viewer['viewed_at']?.toString() ?? ''),
          );
        }),
        if (viewers.isEmpty) const ListTile(title: Text('No views yet')),
      ],
    )));
  }

  Future<void> delete() async {
    setState(() => busy = true);
    try {
      await MediaService.instance.deleteStory(current);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete story.')));
    } finally { if (mounted) setState(() => busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final story = current;
    final video = story['media_type'] == 'video';
    final author = story['author_username']?.toString() ?? 'Creator';
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapUp: (details) {
          if (details.localPosition.dx < MediaQuery.sizeOf(context).width / 2) previous();
          else next();
        },
        child: Stack(fit: StackFit.expand, children: [
          if (video)
            _StoryVideo(key: ValueKey(story['id']), url: story['signed_media_url'].toString())
          else
            Image.network(story['signed_media_url'].toString(), key: ValueKey(story['id']), fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const Center(child: Icon(Icons.broken_image, size: 56))),
          SafeArea(child: Column(children: [
            Padding(padding: const EdgeInsets.all(10), child: Row(children: [
              Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(8),
                child: LinearProgressIndicator(value: (index + 1) / widget.stories.length,
                  minHeight: 3, backgroundColor: Colors.white30, color: Colors.white))),
            ])),
            ListTile(
              leading: CircleAvatar(child: Text(author.isNotEmpty ? author[0].toUpperCase() : 'V')),
              title: Text('@$author', style: const TextStyle(color: Colors.white)),
              subtitle: Text(story['created_at']?.toString() ?? '',
                style: const TextStyle(color: Colors.white70)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (isMine) IconButton(onPressed: showViewers,
                  icon: const Icon(Icons.visibility_outlined, color: Colors.white)),
                if (isMine) IconButton(onPressed: busy ? null : delete,
                  icon: const Icon(Icons.delete_outline, color: Colors.white)),
                IconButton(onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, color: Colors.white)),
              ]),
            ),
            const Spacer(),
            if ((story['caption'] ?? '').toString().isNotEmpty)
              Padding(padding: const EdgeInsets.all(24),
                child: Text(story['caption'].toString(), textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 18))),
          ])),
        ]),
      ),
    );
  }
}

class _StoryVideo extends StatefulWidget {
  const _StoryVideo({super.key, required this.url});
  final String url;
  @override
  State<_StoryVideo> createState() => _StoryVideoState();
}
class _StoryVideoState extends State<_StoryVideo> {
  late final VideoPlayerController controller;
  bool ready = false;
  @override
  void initState() {
    super.initState();
    controller = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    controller.initialize().then((_) {
      if (!mounted) return;
      controller.setLooping(false);
      controller.play();
      setState(() => ready = true);
    }).catchError((_) {});
  }
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => ready
    ? Center(child: AspectRatio(aspectRatio: controller.value.aspectRatio,
        child: VideoPlayer(controller)))
    : const Center(child: CircularProgressIndicator());
}
