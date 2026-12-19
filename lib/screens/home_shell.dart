import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';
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
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          height: 64,
          decoration: const BoxDecoration(
            color: Color(0xFF11141C),
            border: Border(top: BorderSide(color: Color(0xFF242631), width: 0.6)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _InstagramNavIcon(icon: Icons.home_filled, outlineIcon: Icons.home_outlined,
                selected: index == 0, onTap: () => selectTab(0)),
              _InstagramNavIcon(icon: Icons.smart_display, outlineIcon: Icons.smart_display_outlined,
                selected: index == 2, onTap: () => selectTab(2)),
              _InstagramNavIcon(icon: Icons.add_box, outlineIcon: Icons.add_box_outlined,
                selected: index == 3, onTap: () => selectTab(3)),
              _InstagramNavIcon(icon: Icons.send, outlineIcon: Icons.send_outlined,
                selected: index == 4, onTap: () => selectTab(4), notificationDot: true),
              _InstagramNavIcon(icon: Icons.search, outlineIcon: Icons.search,
                selected: index == 1, onTap: () => selectTab(1)),
              _InstagramNavIcon(icon: Icons.account_circle, outlineIcon: Icons.account_circle_outlined,
                selected: index == 6, onTap: () => selectTab(6), notificationDot: true),
              _InstagramNavIcon(icon: Icons.account_balance_wallet, outlineIcon: Icons.account_balance_wallet_outlined,
                selected: index == 7, onTap: () => selectTab(7)),
            ],
          ),
        ),
      ),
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
  bool uploadingPhoto = false;

  Future<void> changeProfilePhoto() async {
    if (uploadingPhoto) return;
    final selected = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 85, maxWidth: 1200);
    if (selected == null || !mounted) return;
    setState(() => uploadingPhoto = true);
    try {
      final name = selected.name;
      final ext = name.contains('.') ? name.split('.').last : 'jpg';
      await PostService.instance.uploadProfilePhoto(await selected.readAsBytes(), extension: ext);
      if (mounted) setState(() => profile = PostService.instance.loadProfile(currentUserId));
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profile picture updated.')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not update profile picture. Check storage permissions and connection.')));
    } finally { if (mounted) setState(() => uploadingPhoto = false); }
  }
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
    String visibility = data['account_visibility']?.toString() == 'private' ? 'private' : 'public';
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
          const SizedBox(height: 10),
          StatefulBuilder(builder: (context, updateDialog) => DropdownButtonFormField<String>(
            value: visibility, decoration: const InputDecoration(labelText: 'Account privacy'),
            items: const [DropdownMenuItem(value: 'public', child: Text('Public — anyone can follow')),
              DropdownMenuItem(value: 'private', child: Text('Private — approve follow requests'))],
            onChanged: (value) { if (value != null) updateDialog(() => visibility = value); },
          )),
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
          fullName: fullName.text, bio: bio.text, website: website.text, visibility: visibility);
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
          Center(child: Stack(clipBehavior: Clip.none, children: [
            CircleAvatar(radius: 48, backgroundColor: const Color(0xFFFF3158),
              backgroundImage: data['photo_url'] is String ? NetworkImage(data['photo_url'] as String) : null,
              child: data['photo_url'] == null ? Text(username.isNotEmpty ? username[0].toUpperCase() : 'V',
                style: const TextStyle(fontSize: 28)) : null),
            Positioned(right: -2, bottom: 0, child: Material(
              color: const Color(0xFFFF3158), shape: const CircleBorder(),
              child: IconButton(onPressed: uploadingPhoto ? null : changeProfilePhoto,
                tooltip: 'Change profile picture', icon: uploadingPhoto
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.camera_alt_outlined, color: Colors.white, size: 19)),
            )),
          ])),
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

class _InstagramNavIcon extends StatelessWidget {
  const _InstagramNavIcon({required this.icon, required this.outlineIcon,
    required this.selected, required this.onTap, this.notificationDot = false});
  final IconData icon;
  final IconData outlineIcon;
  final bool selected;
  final bool notificationDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: SizedBox(width: 44, height: 56, child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Stack(clipBehavior: Clip.none, children: [
          Icon(selected ? icon : outlineIcon, size: 27, color: selected ? Colors.white : const Color(0xFFE8E8EC)),
          if (notificationDot)
            Positioned(right: -4, bottom: -1, child: Container(width: 8, height: 8,
              decoration: const BoxDecoration(color: Color(0xFFFF3158), shape: BoxShape.circle))),
        ]),
        const SizedBox(height: 3),
        AnimatedContainer(duration: const Duration(milliseconds: 180),
          width: selected ? 16 : 0, height: 2.5,
          decoration: BoxDecoration(color: const Color(0xFFFF3158), borderRadius: BorderRadius.circular(2))),
      ],
    )),
  );
}
