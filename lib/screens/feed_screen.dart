import 'package:flutter/material.dart';
import '../services/post_service.dart';
import '../widgets/post_card.dart';
import 'story_screens.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});
  @override
  State<FeedScreen> createState() => _FeedScreenState();
}
class _FeedScreenState extends State<FeedScreen> {
  late Future<List<Map<String, dynamic>>> posts;
  int storyVersion = 0;
  @override
  void initState() { super.initState(); posts = PostService.instance.loadFeed(); }
  Future<void> refresh() async {
    final next = PostService.instance.loadFeed();
    setState(() => posts = next);
    await next;
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('videogram',
      style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: -1)),
      actions: [IconButton(onPressed: refresh, icon: const Icon(Icons.refresh_rounded))]),
    body: Column(children: [
      StoryTray(key: ValueKey(storyVersion), onChanged: () => setState(() => storyVersion++)),
      Expanded(child: RefreshIndicator(onRefresh: refresh,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: posts, builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) return ListView(children: const [
              SizedBox(height: 120), Icon(Icons.cloud_off_outlined, size: 48),
              SizedBox(height: 12), Center(child: Text('Could not load feed. Pull down to retry.'))]);
            final items = snapshot.data ?? [];
            if (items.isEmpty) return ListView(children: const [
              SizedBox(height: 120), Icon(Icons.video_library_outlined, size: 52),
              SizedBox(height: 14), Center(child: Text('Your feed is ready for its first post.'))]);
            return ListView.builder(padding: const EdgeInsets.only(bottom: 20),
              itemCount: items.length,
              itemBuilder: (context, index) => PostCard(post: items[index]));
          },
        ),
      )),
    ]),
  );
}
