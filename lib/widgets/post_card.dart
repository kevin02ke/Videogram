import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../screens/comments_screen.dart';
import '../services/post_service.dart';

class PostCard extends StatefulWidget {
  const PostCard({super.key, required this.post});
  final Map<String, dynamic> post;
  @override
  State<PostCard> createState() => _PostCardState();
}
class _PostCardState extends State<PostCard> with SingleTickerProviderStateMixin {
  late bool liked;
  late int likes;
  bool busy = false;
  late final AnimationController heartController;
  late final Animation<double> heartScale;
  late final Animation<double> heartOpacity;

  @override
  void initState() {
    super.initState();
    liked = widget.post['viewer_liked'] == true;
    likes = (widget.post['like_count'] as num?)?.toInt() ?? 0;
    heartController = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
    heartScale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.35, end: 1.18).chain(CurveTween(curve: Curves.easeOutBack)), weight: 55),
      TweenSequenceItem(tween: Tween(begin: 1.18, end: 0.92).chain(CurveTween(curve: Curves.easeInOut)), weight: 20),
      TweenSequenceItem(tween: Tween(begin: 0.92, end: 1.0).chain(CurveTween(curve: Curves.easeOut)), weight: 25),
    ]).animate(heartController);
    heartOpacity = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: 1.0), weight: 15),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.0), weight: 55),
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
    ]).animate(CurvedAnimation(parent: heartController, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    heartController.dispose();
    super.dispose();
  }

  Future<void> toggleLike() async {
    if (busy) return;
    final wasLiked = liked;
    setState(() { busy = true; liked = !wasLiked; likes += wasLiked ? -1 : 1; });
    try {
      await PostService.instance.toggleLike(widget.post['id'].toString(), wasLiked);
    } catch (_) {
      if (mounted) {
        setState(() { liked = wasLiked; likes += wasLiked ? 1 : -1; });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not update like.')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void likeOnDoubleTap() {
    heartController.forward(from: 0);
    if (!liked) toggleLike();
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.post['profiles'] as Map<String, dynamic>? ?? {};
    final name = profile['username']?.toString() ?? 'videogram_user';
    final media = (widget.post['media_urls'] as List<dynamic>? ?? const []).cast<String>();
    final caption = widget.post['caption']?.toString() ?? '';
    final postId = widget.post['id'].toString();
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 14),
      color: const Color(0xFF11141C), clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: CircleAvatar(backgroundColor: const Color(0xFFFF3158),
            backgroundImage: profile['photo_url'] is String ? NetworkImage(profile['photo_url'] as String) : null,
            child: profile['photo_url'] == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : 'V') : null),
          title: Row(children: [
            Flexible(child: Text('@$name', style: const TextStyle(fontWeight: FontWeight.bold))),
            if (profile['verified_badge'] == true)
              const Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.verified, size: 16, color: Colors.lightBlueAccent)),
          ]),
          trailing: const Icon(Icons.more_horiz),
        ),
        if (media.isNotEmpty && media.first.startsWith('http'))
          GestureDetector(
            onDoubleTap: likeOnDoubleTap,
            child: Stack(alignment: Alignment.center, children: [
              CachedNetworkImage(imageUrl: media.first, width: double.infinity, fit: BoxFit.cover,
                placeholder: (_, __) => const SizedBox(height: 220, child: Center(child: CircularProgressIndicator())),
                errorWidget: (_, __, ___) => const SizedBox(height: 180, child: Center(child: Icon(Icons.broken_image_outlined)))),
              IgnorePointer(child: AnimatedBuilder(
                animation: heartController,
                builder: (context, child) => Opacity(
                  opacity: heartOpacity.value,
                  child: Transform.scale(scale: heartScale.value, child: child),
                ),
                child: const Icon(Icons.favorite_rounded, size: 104, color: Colors.white,
                  shadows: [Shadow(color: Color(0x99FF3158), blurRadius: 28)]),
              )),
            ]),
          ),
        Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 0), child: Row(children: [
          IconButton(onPressed: busy ? null : toggleLike,
            icon: AnimatedScale(duration: const Duration(milliseconds: 180), curve: Curves.easeOutBack,
              scale: liked ? 1.12 : 1.0,
              child: Icon(liked ? Icons.favorite : Icons.favorite_border,
                color: liked ? Colors.redAccent : Colors.white))),
          Text(likes.toString()),
          const SizedBox(width: 16),
          IconButton(onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => CommentsScreen(postId: postId))),
            icon: const Icon(Icons.mode_comment_outlined)),
          Text((widget.post['comment_count'] ?? 0).toString()),
        ])),
        if (caption.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Text(caption)),
      ]),
    );
  }
}
