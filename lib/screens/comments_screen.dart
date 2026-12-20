import 'package:flutter/material.dart';
import '../services/post_service.dart';

class CommentsScreen extends StatefulWidget {
  const CommentsScreen({super.key, required this.postId});
  final String postId;
  @override
  State<CommentsScreen> createState() => _CommentsScreenState();
}

class _CommentsScreenState extends State<CommentsScreen> {
  final controller = TextEditingController();
  late Future<List<Map<String, dynamic>>> comments;
  bool sending = false;

  @override
  void initState() {
    super.initState();
    comments = PostService.instance.loadComments(widget.postId);
  }
  @override
  void dispose() { controller.dispose(); super.dispose(); }

  Future<void> reloadComments() async {
    final next = PostService.instance.loadComments(widget.postId);
    setState(() => comments = next);
    await next;
  }

  Future<void> send() async {
    final body = controller.text.trim();
    if (body.isEmpty || sending) return;
    setState(() => sending = true);
    try {
      await PostService.instance.addComment(widget.postId, body);
      controller.clear();
      await reloadComments();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not send comment.')));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Comments')),
    body: Column(children: [
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(
        future: comments,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_outlined, size: 42),
            const SizedBox(height: 10),
            const Text('Unable to load comments.'),
            const SizedBox(height: 8),
            FilledButton.icon(onPressed: reloadComments,
              icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
          ]));
          final items = snapshot.data ?? [];
          if (items.isEmpty) return const Center(child: Text('Be the first to comment.'));
          return ListView.builder(padding: const EdgeInsets.all(12), itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final profile = item['profiles'] as Map<String, dynamic>? ?? {};
              final username = profile['username']?.toString() ?? 'user';
              return ListTile(
                leading: CircleAvatar(
                  backgroundImage: profile['photo_url'] is String
                    ? NetworkImage(profile['photo_url'] as String) : null,
                  child: profile['photo_url'] == null
                    ? Text(username.isNotEmpty ? username[0].toUpperCase() : 'U') : null),
                title: Text('@$username', style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(item['body']?.toString() ?? ''),
              );
            });
        },
      )),
      SafeArea(top: false, child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(children: [
          Expanded(child: TextField(controller: controller, minLines: 1, maxLines: 4,
            textInputAction: TextInputAction.send, onSubmitted: (_) => send(),
            decoration: const InputDecoration(hintText: 'Write a comment…'))),
          const SizedBox(width: 8),
          IconButton.filled(onPressed: sending ? null : send,
            icon: sending ? const SizedBox(height: 18, width: 18,
              child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.send_rounded)),
        ]),
      )),
    ]),
  );
}
