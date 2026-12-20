import 'dart:async';
import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:watermark_kit/watermark_kit.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/services.dart';
import 'package:watermark_kit/watermark_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../services/media_service.dart';

class ReelComposerScreen extends StatefulWidget {
  const ReelComposerScreen({super.key});
  @override
  State<ReelComposerScreen> createState() => _ReelComposerScreenState();
}
class _ReelComposerScreenState extends State<ReelComposerScreen> {
  final picker = ImagePicker();
  final caption = TextEditingController();
  XFile? video;
  bool busy = false;
  double publishProgress = 0;
  bool allowDownloads = true;
  String? error;

  @override
  void dispose() { caption.dispose(); super.dispose(); }

  Future<void> chooseVideo() async {
    final selected = await picker.pickVideo(source: ImageSource.gallery,
      maxDuration: const Duration(minutes: 3));
    if (selected != null && mounted) setState(() { video = selected; error = null; });
  }

  Future<void> publish() async {
    if (video == null || busy) return;
    setState(() { busy = true; error = null; publishProgress = 0; });
    File? rendered;
    StreamSubscription<double>? progressSub;
    try {
      // Burn the animated Z3x/Videogram watermark into the actual uploaded video.
      final watermark = (await rootBundle.load('assets/videogram_watermark.gif'))
          .buffer.asUint8List();
      final task = await WatermarkKit().composeVideo(
        inputVideoPath: video!.path,
        watermarkImage: watermark,
        anchor: 'bottomRight',
        margin: 24,
        widthPercent: 0.30,
        opacity: 0.92,
        codec: 'h264',
      );
      progressSub = task.progress.listen((value) {
        if (mounted) setState(() => publishProgress = value.clamp(0.0, 1.0).toDouble());
      });
      final result = await task.done;
      rendered = File(result.path);
      final watermarkedFile = XFile(result.path);
      final tags = RegExp(r'#([A-Za-z0-9_]+)').allMatches(caption.text)
        .map((match) => match.group(1)!).toSet().toList();
      await MediaService.instance.createReel(file: watermarkedFile,
        caption: caption.text, hashtags: tags, allowDownloads: allowDownloads);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not process or publish reel. Check the video format, size and connection.');
    } finally {
      await progressSub?.cancel();
      try { await rendered?.delete(); } catch (_) {}
      if (mounted) setState(() { busy = false; publishProgress = 0; });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Create reel')),
    body: ListView(padding: const EdgeInsets.all(20), children: [
      Container(height: 230, decoration: BoxDecoration(color: const Color(0xFF171B25),
        borderRadius: BorderRadius.circular(18)),
        child: Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(video == null ? Icons.video_library_outlined : Icons.video_file,
            size: 64, color: Colors.white70),
          const SizedBox(height: 12),
          Padding(padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(video?.name ?? 'Choose a video up to 3 minutes',
              maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center)),
        ]))),
      const SizedBox(height: 14),
      OutlinedButton.icon(onPressed: busy ? null : chooseVideo,
        icon: const Icon(Icons.video_library_outlined), label: const Text('Choose video')),
      const SizedBox(height: 14),
      TextField(controller: caption, maxLines: 4, maxLength: 2200,
        decoration: const InputDecoration(labelText: 'Write a caption',
          hintText: 'Add a description and #hashtags')),
      const SizedBox(height: 10),
      SwitchListTile(
        value: allowDownloads, dense: true, contentPadding: EdgeInsets.zero,
        title: const Text('Allow downloads'),
        subtitle: const Text('Viewers can save this Reel with a Videogram watermark.'),
        onChanged: busy ? null : (value) => setState(() => allowDownloads = value),
      ),
      const Text('Reels are uploaded privately and served only to viewers allowed by the reel audience rules.',
        style: TextStyle(color: Colors.white60)),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12),
        child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
      const SizedBox(height: 18),
      FilledButton(onPressed: video == null || busy ? null : publish,
        child: busy ? SizedBox(height: 20, width: 20,
          child: CircularProgressIndicator(strokeWidth: 2, value: publishProgress > 0 ? publishProgress : null)) : const Text('Publish reel')),
    ]),
  );
}

class ReelsScreen extends StatefulWidget {
  const ReelsScreen({super.key, this.active = true});
  final bool active;
  @override
  State<ReelsScreen> createState() => _ReelsScreenState();
}
class _ReelsScreenState extends State<ReelsScreen> {
  late Future<List<Map<String, dynamic>>> future;
  int activeIndex = 0;
  @override
  void initState() { super.initState(); future = MediaService.instance.loadReels(); }

  Future<void> refresh() async {
    final next = MediaService.instance.loadReels();
    setState(() { future = next; activeIndex = 0; });
    await next;
  }

  Future<void> create() async {
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const ReelComposerScreen()));
    if (result == true && mounted) await refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Reels'),
      actions: [
        IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
        IconButton(onPressed: create, icon: const Icon(Icons.add_circle_outline)),
      ]),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: Column(mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Could not load reels.'),
            TextButton(onPressed: refresh, child: const Text('Try again')),
          ]));
        final reels = snapshot.data ?? [];
        if (reels.isEmpty) return Center(child: Column(mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.movie_creation_outlined, size: 64),
            const SizedBox(height: 12), const Text('No reels yet.'),
            const SizedBox(height: 12), FilledButton.icon(onPressed: create,
              icon: const Icon(Icons.add), label: const Text('Create your first reel')),
          ]));
        return PageView.builder(
          scrollDirection: Axis.vertical,
          itemCount: reels.length,
          onPageChanged: (value) => setState(() => activeIndex = value),
          itemBuilder: (context, index) => _ReelPage(
            key: ValueKey(reels[index]['id']),
            reel: reels[index], active: widget.active && index == activeIndex,
            onComments: () => _showComments(reels[index]),
          ),
        );
      },
    ),
  );

  Future<void> _showComments(Map<String, dynamic> reel) async {
    final controller = TextEditingController();
    List<Map<String, dynamic>> comments = [];
    bool loading = true;
    await showModalBottomSheet(context: context, isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(builder: (context, setSheetState) {
        Future<void> load() async {
          try {
            final rows = await MediaService.instance.loadReelComments(reel['id'].toString());
            setSheetState(() { comments = rows; loading = false; });
          } catch (_) { setSheetState(() => loading = false); }
        }
        if (loading) load();
        Future<void> send() async {
          final body = controller.text.trim();
          if (body.isEmpty) return;
          try {
            await MediaService.instance.addReelComment(reel['id'].toString(), body);
            controller.clear();
            final rows = await MediaService.instance.loadReelComments(reel['id'].toString());
            setSheetState(() { comments = rows; });
          } catch (_) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Could not add comment.')));
          }
        }
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SizedBox(height: MediaQuery.sizeOf(context).height * .68,
            child: Column(children: [
              const ListTile(title: Text('Comments')),
              Expanded(child: loading ? const Center(child: CircularProgressIndicator())
                : ListView(children: comments.map((comment) {
                    final profile = comment['profiles'] as Map<String, dynamic>? ?? {};
                    return ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                      title: Text('@${profile['username'] ?? 'creator'}'),
                      subtitle: Text(comment['body']?.toString() ?? ''),
                    );
                  }).toList())),
              Padding(padding: const EdgeInsets.all(12), child: Row(children: [
                Expanded(child: TextField(controller: controller,
                  decoration: const InputDecoration(hintText: 'Add a comment'))),
                IconButton(onPressed: send, icon: const Icon(Icons.send, color: Color(0xFFFF3158))),
              ])),
            ]),
          ),
        );
      }),
    );
    controller.dispose();
  }
}

class _ReelPage extends StatefulWidget {
  const _ReelPage({super.key, required this.reel, required this.active, required this.onComments});
  final Map<String, dynamic> reel;
  final bool active;
  final VoidCallback onComments;
  @override
  State<_ReelPage> createState() => _ReelPageState();
}
class _ReelPageState extends State<_ReelPage> {
  late VideoPlayerController controller;
  bool initialized = false;
  bool liked = false;
  bool likeBusy = false;
  int likes = 0;
  bool showControls = false;
  bool downloading = false;
  double downloadProgress = 0;

  @override
  void initState() {
    super.initState();
    liked = widget.reel['viewer_liked'] == true;
    likes = (widget.reel['like_count'] as num?)?.toInt() ?? 0;
    controller = VideoPlayerController.networkUrl(
      Uri.parse(widget.reel['signed_video_url'].toString()));
    controller.initialize().then((_) {
      if (!mounted) return;
      controller.setLooping(true);
      setState(() => initialized = true);
      if (widget.active) { controller.play(); _setScreenAwake(true); }
    }).catchError((_) {
      if (mounted) setState(() => initialized = false);
    });
  }

  @override
  void didUpdateWidget(covariant _ReelPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active && initialized) {
      if (widget.active) { controller.play(); _setScreenAwake(true); } else { controller.pause(); _setScreenAwake(false); }
    }
  }

  Future<void> _setScreenAwake(bool awake) async {
    try { if (awake) { await WakelockPlus.enable(); } else { await WakelockPlus.disable(); } } catch (_) {}
  }

  @override
  void dispose() { _setScreenAwake(false); controller.dispose(); super.dispose(); }

  Future<void> downloadWithWatermark() async {
    if (downloading || !initialized) return;
    setState(() { downloading = true; downloadProgress = 0; });
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 25);
    File? original;
    File? rendered;
    StreamSubscription<double>? progressSub;
    try {
      final sourceUrl = widget.reel['signed_video_url']?.toString() ?? '';
      if (!sourceUrl.startsWith('https://')) throw Exception('This video link is not available for download.');
      final directory = await getTemporaryDirectory();
      final safeId = widget.reel['id'].toString().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      original = File('${directory.path}/videogram_${safeId}_source.mp4');
      final request = await http.getUrl(Uri.parse(sourceUrl));
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw Exception('Could not fetch the video (HTTP ${response.statusCode}).');
      }
      final totalBytes = response.contentLength;
      var receivedBytes = 0;
      final sink = original.openWrite();
      await response.listen((chunk) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (mounted && totalBytes > 0) {
          setState(() => downloadProgress = (receivedBytes / totalBytes * 0.5).clamp(0.0, 0.5));
        }
      }).asFuture<void>();
      await sink.flush();
      await sink.close();

      final animatedWatermark = (await rootBundle.load('assets/videogram_watermark.gif'))
          .buffer.asUint8List();
      final task = await WatermarkKit().composeVideo(
        inputVideoPath: original.path,
        watermarkImage: animatedWatermark,
        anchor: 'bottomRight',
        margin: 24,
        widthPercent: 0.30,
        opacity: 0.92,
        codec: 'h264',
      );
      progressSub = task.progress.listen((value) {
        if (mounted) setState(() => downloadProgress = (0.5 + value.clamp(0.0, 1.0) * 0.5).clamp(0.0, 1.0).toDouble());
      });
      final result = await task.done;
      rendered = File(result.path);
      await Gal.putVideo(result.path, album: 'Videogram');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Watermarked video saved to your gallery.')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Download failed: ${error.toString().replaceFirst('Exception: ', '')}')));
    } finally {
      await progressSub?.cancel();
      http.close(force: true);
      try { await original?.delete(); } catch (_) {}
      try { await rendered?.delete(); } catch (_) {}
      if (mounted) setState(() { downloading = false; downloadProgress = 0; });
    }
  }

  Future<void> toggleLike() async {
    if (likeBusy) return;
    final wasLiked = liked;
    setState(() { likeBusy = true; liked = !wasLiked; likes += wasLiked ? -1 : 1; });
    try {
      await MediaService.instance.toggleReelLike(widget.reel['id'].toString(), wasLiked);
    } catch (_) {
      if (mounted) setState(() { liked = wasLiked; likes += wasLiked ? 1 : -1; });
    } finally { if (mounted) setState(() => likeBusy = false); }
  }

  @override
  Widget build(BuildContext context) {
    final author = widget.reel['author_username']?.toString() ?? 'creator';
    final downloadAllowed = widget.reel['allow_downloads'] != false;
    return GestureDetector(
      onTap: () {
        if (!initialized) return;
        if (controller.value.isPlaying) { controller.pause(); _setScreenAwake(false); } else { controller.play(); _setScreenAwake(true); }
        setState(() => showControls = true);
      },
      child: Stack(fit: StackFit.expand, children: [
        Container(color: Colors.black),
        if (initialized)
          Center(child: AspectRatio(aspectRatio: controller.value.aspectRatio,
            child: VideoPlayer(controller)))
        else
          const Center(child: CircularProgressIndicator()),
        if (showControls && initialized)
          Center(child: Icon(controller.value.isPlaying ? Icons.pause_circle_outline : Icons.play_circle_outline,
            size: 72, color: Colors.white70)),
        Positioned(left: 16, right: 88, bottom: 26, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('@$author', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
            const SizedBox(height: 8),
            Text(widget.reel['caption']?.toString() ?? '', maxLines: 4,
              overflow: TextOverflow.ellipsis),
            const SizedBox(height: 8),
            Row(children: [
              const Icon(Icons.music_note, size: 16),
              const SizedBox(width: 4),
              Text(widget.reel['audio_title']?.toString() ?? 'Original audio',
                style: const TextStyle(fontSize: 12)),
            ]),
          ],
        )),
        Positioned(right: 12, bottom: 32, child: Column(children: [
          IconButton(onPressed: likeBusy ? null : toggleLike,
            icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
              color: liked ? Colors.redAccent : Colors.white, size: 32)),
          Text(likes.toString()),
          const SizedBox(height: 18),
          IconButton(onPressed: widget.onComments,
            icon: const Icon(Icons.mode_comment_outlined, size: 30)),
          Text((widget.reel['comment_count'] ?? 0).toString()),
          const SizedBox(height: 18),
          IconButton(
            tooltip: !downloadAllowed ? 'Creator disabled downloads'
              : downloading ? 'Applying Videogram watermark' : 'Download with watermark',
            onPressed: !downloadAllowed || downloading ? null : downloadWithWatermark,
            icon: !downloadAllowed
              ? const Icon(Icons.download_for_offline_outlined, size: 30, color: Colors.white38)
              : downloading
                ? SizedBox(width: 30, height: 30, child: Stack(alignment: Alignment.center, children: [
                    CircularProgressIndicator(value: downloadProgress > 0 ? downloadProgress : null, strokeWidth: 2.5, color: const Color(0xFFFF7890)),
                    Text('${(downloadProgress * 100).round()}', style: const TextStyle(fontSize: 8, fontWeight: FontWeight.bold)),
                  ]))
                : const Icon(Icons.download_rounded, size: 30)),
          if (downloading) Text('${(downloadProgress * 100).round()}%', style: const TextStyle(fontSize: 11)),
          const SizedBox(height: 18),
          const Icon(Icons.share_outlined, size: 28),
        ])),
      ]),
    );
  }
}
