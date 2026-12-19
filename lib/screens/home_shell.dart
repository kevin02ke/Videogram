import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/post_service.dart';
import '../widgets/post_card.dart';
import 'feed_screen.dart';
import 'create_post_screen.dart';
import 'discover_screen.dart';
import 'reels_screen.dart';
import 'messaging_screen.dart';
import 'earn_screen.dart';
import 'announcements_screen.dart';
import 'about_videogram_screen.dart';
import 'escrow_admin_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}
class _HomeShellState extends State<HomeShell> {
  int index = 0;
  int feedVersion = 0;
  int profileVersion = 0;
  int activityVersion = 0;
  int reelsVersion = 0;

  void selectTab(int value) {
    setState(() {
      index = value;
      if (value == 2) reelsVersion++;
      if (value == 5) activityVersion++;
      if (value == 6) profileVersion++;
    });
  }

  void postPublished() {
    setState(() { feedVersion++; profileVersion++; });
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      FeedScreen(key: ValueKey(feedVersion), onNavigate: selectTab),
      const DiscoverScreen(),
      ReelsScreen(key: ValueKey(reelsVersion), active: index == 2),
      CreatePostScreen(onPublished: postPublished),
      const InboxScreen(),
      _ActivityScreen(key: ValueKey(activityVersion)),
      _ProfileScreen(key: ValueKey(profileVersion)),
      const EarnScreen(),
      const AnnouncementsScreen(),
      const AboutVideogramScreen(),
      const EscrowAdminScreen(),
    ];
    return Scaffold(
      body: IndexedStack(index: index, children: screens),
      bottomNavigationBar: NavigationBar(
        selectedIndex: const [0, 1, 3, 4, 6].contains(index) ? const [0, 1, 3, 4, 6].indexOf(index) : 0,
        onDestinationSelected: (value) => selectTab(const [0, 1, 3, 4, 6][value]),
        backgroundColor: const Color(0xFF11141C),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: 'Discover'),
          NavigationDestination(icon: Icon(Icons.add_circle_outline), selectedIcon: Icon(Icons.add_circle), label: 'Create'),
          NavigationDestination(icon: Icon(Icons.forum_outlined), selectedIcon: Icon(Icons.forum), label: 'Chats'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ]),
    );
  }
}

class _ActivityScreen extends StatefulWidget {
  const _ActivityScreen({super.key});
  @override
  State<_ActivityScreen> createState() => _ActivityScreenState();
}
class _ActivityScreenState extends State<_ActivityScreen> {
  late Future<List<Map<String, dynamic>>> activity;
  @override
  void initState() { super.initState(); activity = PostService.instance.loadActivity(); }
  Future<void> refresh() async {
    final next = PostService.instance.loadActivity();
    setState(() => activity = next);
    await next;
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Activity'),
      actions: [IconButton(onPressed: refresh, icon: const Icon(Icons.refresh))]),
    body: RefreshIndicator(onRefresh: refresh,
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: activity,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) return ListView(children: const [
            SizedBox(height: 120), Center(child: Text('Could not load activity. Pull to retry.'))]);
          final items = snapshot.data ?? [];
          if (items.isEmpty) return ListView(children: const [
            SizedBox(height: 120), Center(child: Icon(Icons.notifications_none, size: 48)),
            SizedBox(height: 12), Center(child: Text('You are all caught up.'))]);
          return ListView.builder(itemCount: items.length, itemBuilder: (context, index) {
            final item = items[index];
            return ListTile(
              leading: const CircleAvatar(child: Icon(Icons.notifications_active_outlined)),
              title: Text(item['title']?.toString() ?? 'Videogram update'),
              subtitle: Text(item['body']?.toString() ?? ''),
              trailing: item['is_read'] == false ? const Icon(Icons.circle, size: 9, color: Color(0xFFFF3158)) : null,
            );
          });
        },
      )),
  );
}

class _ProfileScreen extends StatefulWidget {
  const _ProfileScreen({super.key});
  @override
  State<_ProfileScreen> createState() => _ProfileScreenState();
}
class _ProfileScreenState extends State<_ProfileScreen> {
  late Future<Map<String, dynamic>?> profile;
  late Future<List<Map<String, dynamic>>> posts;
  String get currentUserId => Supabase.instance.client.auth.currentUser!.id;
  @override
  void initState() {
    super.initState();
    profile = PostService.instance.loadProfile(currentUserId);
    posts = PostService.instance.loadUserPosts(currentUserId);
  }

  Future<void> editProfile(Map<String, dynamic> data) async {
    final username = TextEditingController(text: data['username']?.toString() ?? '');
    final fullName = TextEditingController(text: data['full_name']?.toString() ?? '');
    final bio = TextEditingController(text: data['bio']?.toString() ?? '');
    final website = TextEditingController(text: data['website']?.toString() ?? '');
    final formKey = GlobalKey<FormState>();
    final save = await showDialog<bool>(context: context, builder: (dialogContext) => AlertDialog(
      title: const Text('Edit profile'),
      content: SingleChildScrollView(child: Form(key: formKey, child: Column(
        mainAxisSize: MainAxisSize.min, children: [
          TextFormField(controller: username, decoration: const InputDecoration(labelText: 'Username'),
            validator: (value) => (value ?? '').trim().length < 3 ? 'At least 3 characters' : null),
          TextField(controller: fullName, decoration: const InputDecoration(labelText: 'Full name')),
          TextField(controller: bio, maxLines: 3, decoration: const InputDecoration(labelText: 'Bio')),
          TextField(controller: website, decoration: const InputDecoration(labelText: 'Website')),
        ],
      ))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
        FilledButton(onPressed: () { if (formKey.currentState!.validate()) Navigator.pop(dialogContext, true); },
          child: const Text('Save')),
      ],
    ));
    if (save == true) {
      try {
        await PostService.instance.updateProfile(username: username.text,
          fullName: fullName.text, bio: bio.text, website: website.text);
        if (mounted) setState(() => profile = PostService.instance.loadProfile(currentUserId));
      } catch (_) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save profile. Check username availability.')));
      }
    }
    username.dispose(); fullName.dispose(); bio.dispose(); website.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Profile')),
    body: FutureBuilder<Map<String, dynamic>?>(
      future: profile,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        final data = snapshot.data ?? {};
        final username = data['username']?.toString()
          ?? Supabase.instance.client.auth.currentUser?.email?.split('@').first ?? 'Creator';
        return ListView(padding: const EdgeInsets.all(24), children: [
          CircleAvatar(radius: 42, backgroundColor: const Color(0xFFFF3158),
            backgroundImage: data['photo_url'] is String ? NetworkImage(data['photo_url'] as String) : null,
            child: data['photo_url'] == null ? Text(username.isNotEmpty ? username[0].toUpperCase() : 'V',
              style: const TextStyle(fontSize: 28)) : null),
          const SizedBox(height: 16),
          Center(child: Text('@$username', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold))),
          if ((data['full_name'] ?? '').toString().isNotEmpty) Center(child: Text(data['full_name'].toString())),
          const SizedBox(height: 18),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            _ProfileStat(value: data['posts_count'], label: 'Posts'),
            _ProfileStat(value: data['followers_count'], label: 'Followers', onTap: () =>
              showModalBottomSheet<void>(context: context, isScrollControlled: true,
                builder: (_) => FollowListSheet(profileId: currentUserId, following: false))),
            _ProfileStat(value: data['following_count'], label: 'Following', onTap: () =>
              showModalBottomSheet<void>(context: context, isScrollControlled: true,
                builder: (_) => FollowListSheet(profileId: currentUserId, following: true))),
          ]),
          if ((data['bio'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 16), Text(data['bio'].toString(), textAlign: TextAlign.center),
          ],
          const SizedBox(height: 20),
          OutlinedButton.icon(onPressed: () => editProfile(data),
            icon: const Icon(Icons.edit_outlined), label: const Text('Edit profile')),
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: () => Supabase.instance.client.auth.signOut(),
            icon: const Icon(Icons.logout), label: const Text('Sign out')),
          const SizedBox(height: 24),
          const Text('Your posts', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: posts,
            builder: (context, postSnapshot) {
              if (postSnapshot.connectionState == ConnectionState.waiting) return const Padding(
                padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
              if (postSnapshot.hasError) return const Text('Could not load your posts.');
              final items = postSnapshot.data ?? [];
              if (items.isEmpty) return const Text('Your published posts will appear here.');
              return Column(children: items.map((post) => PostCard(post: post)).toList());
            },
          ),
        ]);
      },
    ),
  );
}
class _ProfileStat extends StatelessWidget {
  const _ProfileStat({required this.value, required this.label, this.onTap});
  final dynamic value;
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap, borderRadius: BorderRadius.circular(12),
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(children: [
        Text(value?.toString() ?? '0', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(color: Colors.white60)),
          if (onTap != null) const Icon(Icons.chevron_right, size: 14, color: Colors.white38),
        ]),
      ])),
  );
}
