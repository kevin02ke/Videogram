import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'feed_screen.dart';
import 'create_post_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}
class _HomeShellState extends State<HomeShell> {
  int index = 0;
  int feedVersion = 0;
  @override
  Widget build(BuildContext context) {
    final screens = [
      FeedScreen(key: ValueKey(feedVersion)),
      const _Placeholder(icon: Icons.explore_outlined, title: 'Discover', message: 'Find creators and videos.'),
      CreatePostScreen(onPublished: () => setState(() => feedVersion++)),
      const _Placeholder(icon: Icons.notifications_none, title: 'Activity', message: 'Your likes, follows and updates will appear here.'),
      const _ProfileScreen(),
    ];
    return Scaffold(
      body: IndexedStack(index: index, children: screens),
      bottomNavigationBar: NavigationBar(selectedIndex: index, onDestinationSelected: (v) => setState(() => index = v),
        backgroundColor: const Color(0xFF11141C), destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.explore_outlined), selectedIcon: Icon(Icons.explore), label: 'Discover'),
          NavigationDestination(icon: Icon(Icons.add_circle_outline), selectedIcon: Icon(Icons.add_circle), label: 'Create'),
          NavigationDestination(icon: Icon(Icons.notifications_none), selectedIcon: Icon(Icons.notifications), label: 'Activity'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ]),
    );
  }
}
class _ProfileScreen extends StatelessWidget {
  const _ProfileScreen();
  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    final username = user?.userMetadata?['username']?.toString() ?? user?.email?.split('@').first ?? 'Creator';
    return Scaffold(appBar: AppBar(title: const Text('Profile')),
      body: Padding(padding: const EdgeInsets.all(24), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(radius: 38, backgroundColor: const Color(0xFFFF3158),
          child: Text(username.isNotEmpty ? username[0].toUpperCase() : 'V', style: const TextStyle(fontSize: 28))),
        const SizedBox(height: 16), Text('@$username', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6), Text(user?.email ?? '', style: const TextStyle(color: Colors.white60)),
        const Spacer(), OutlinedButton.icon(onPressed: () => Supabase.instance.client.auth.signOut(),
          icon: const Icon(Icons.logout), label: const Text('Sign out')),
      ])));
  }
}
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.icon, required this.title, required this.message});
  final IconData icon; final String title; final String message;
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(title)),
    body: Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 56, color: const Color(0xFFFF3158)), const SizedBox(height: 16),
      Text(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8), Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
    ]))));
}
