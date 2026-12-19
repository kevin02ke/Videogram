import 'package:flutter/material.dart';
import '../services/post_service.dart';
import '../widgets/post_card.dart';
import 'story_screens.dart';

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, required this.onNavigate});
  final ValueChanged<int> onNavigate;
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
  void navigateFromDrawer(int destination) {
    Navigator.of(context).pop();
    widget.onNavigate(destination);
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    drawer: Drawer(
      child: SafeArea(child: Column(children: [
        const UserAccountsDrawerHeader(
          accountName: Text('Videogram Official'),
          accountEmail: Text('Developed & maintained by Z3x Team'),
          currentAccountPicture: CircleAvatar(
            backgroundColor: Color(0xFFFF3158),
            child: Icon(Icons.play_arrow_rounded, color: Colors.white, size: 34)),
          decoration: BoxDecoration(color: Color(0xFF171A23)),
        ),
        _MenuDestination(icon: Icons.home_outlined, label: 'Home', destination: 0, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.explore_outlined, label: 'Discover', destination: 1, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.video_collection_outlined, label: 'Reels', destination: 2, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.add_circle_outline, label: 'Create post', destination: 3, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.forum_outlined, label: 'Messages', destination: 4, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.notifications_none, label: 'Activity', destination: 5, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.person_outline, label: 'Profile', destination: 6, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.account_balance_wallet_outlined, label: 'Earn & Wallet', destination: 7, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.campaign_outlined, label: 'What\'s New', destination: 8, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.info_outline_rounded, label: 'About Videogram', destination: 9, onTap: navigateFromDrawer),
        _MenuDestination(icon: Icons.gavel_outlined, label: 'Escrow review (staff)', destination: 10, onTap: navigateFromDrawer),
      ])),
    ),
    appBar: AppBar(
      leading: Builder(builder: (context) => IconButton(
        tooltip: 'Open menu',
        icon: const Icon(Icons.menu_rounded),
        onPressed: () => Scaffold.of(context).openDrawer())),
      title: const Text('videogram',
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
            if (snapshot.hasError) return ListView(children: [
              const SizedBox(height: 96),
              const Center(child: Icon(Icons.cloud_off_rounded, size: 56, color: Color(0xFFFF7890))),
              const SizedBox(height: 14),
              const Center(child: Text('Your feed could not connect', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              const SizedBox(height: 8),
              const Center(child: Padding(padding: EdgeInsets.symmetric(horizontal: 28), child: Text('Check your connection and try again. Your account and posts are safe.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)))),
              const SizedBox(height: 18),
              Center(child: FilledButton.icon(onPressed: refresh, icon: const Icon(Icons.refresh_rounded), label: const Text('Retry feed'))),
            ]);
            final items = snapshot.data ?? [];
            if (items.isEmpty) return ListView(children: const [
              SizedBox(height: 96), Center(child: Icon(Icons.video_library_outlined, size: 56, color: Color(0xFFFF7890))),
              SizedBox(height: 14), Center(child: Text('Your feed is just getting started', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              SizedBox(height: 8), Center(child: Padding(padding: EdgeInsets.symmetric(horizontal: 28), child: Text('Follow creators or share your first post to bring your feed to life.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60)))),]);
            return ListView.builder(padding: const EdgeInsets.only(bottom: 20),
              itemCount: items.length,
              itemBuilder: (context, index) => PostCard(post: items[index]));
          },
        ),
      )),
    ]),
  );
}

class _MenuDestination extends StatelessWidget {
  const _MenuDestination({required this.icon, required this.label, required this.destination, required this.onTap});
  final IconData icon;
  final String label;
  final int destination;
  final ValueChanged<int> onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon), title: Text(label),
    onTap: () => onTap(destination));
}
