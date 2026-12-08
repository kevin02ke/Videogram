import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../services/post_service.dart';

class PostCard extends StatefulWidget {
  const PostCard({super.key, required this.post});
  final Map<String, dynamic> post;
  @override
  State<PostCard> createState() => _PostCardState();
}
class _PostCardState extends State<PostCard> {
  bool liked = false, busy = false;
  Future<void> toggleLike() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await PostService.instance.toggleLike(widget.post['id'].toString(), liked);
      if (mounted) setState(() => liked = !liked);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not update like.')));
    } finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) {
    final profile = widget.post['profiles'] as Map<String, dynamic>? ?? {};
    final name = profile['username']?.toString() ?? 'videogram_user';
    final media = (widget.post['media_urls'] as List<dynamic>? ?? const []).cast<String>();
    final caption = widget.post['caption']?.toString() ?? '';
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 14), color: const Color(0xFF11141C), clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          leading: CircleAvatar(backgroundColor: const Color(0xFFFF3158),
            backgroundImage: profile['photo_url'] is String ? NetworkImage(profile['photo_url'] as String) : null,
            child: profile['photo_url'] == null ? Text(name.isNotEmpty ? name[0].toUpperCase() : 'V') : null),
          title: Text('@$name', style: const TextStyle(fontWeight: FontWeight.bold)),
          trailing: const Icon(Icons.more_horiz),
        ),
        if (media.isNotEmpty && media.first.startsWith('http'))
          CachedNetworkImage(imageUrl: media.first, width: double.infinity, fit: BoxFit.cover,
            placeholder: (_, __) => const SizedBox(height: 220, child: Center(child: CircularProgressIndicator())),
            errorWidget: (_, __, ___) => const SizedBox(height: 180, child: Center(child: Icon(Icons.broken_image_outlined)))),
        Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 0), child: Row(children: [
          IconButton(onPressed: busy ? null : toggleLike, icon: Icon(liked ? Icons.favorite : Icons.favorite_border,
            color: liked ? Colors.redAccent : Colors.white)),
          Text('${widget.post['like_count'] ?? 0}'),
          const SizedBox(width: 16), const Icon(Icons.mode_comment_outlined, size: 20),
          const SizedBox(width: 6), Text('${widget.post['comment_count'] ?? 0}'),
        ])),
        if (caption.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Text(caption)),
      ]),
    );
  }
}
