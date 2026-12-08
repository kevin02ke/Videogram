import 'package:flutter/material.dart';
import '../services/post_service.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key});
  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}
class _DiscoverScreenState extends State<DiscoverScreen> {
  final search = TextEditingController();
  List<Map<String, dynamic>> profiles = [];
  bool loading = false;
  String? error;
  @override
  void dispose() { search.dispose(); super.dispose(); }

  Future<void> find(String value) async {
    setState(() { loading = true; error = null; });
    try {
      final result = await PostService.instance.searchProfiles(value);
      if (mounted) setState(() => profiles = result);
    } catch (_) {
      if (mounted) setState(() => error = 'Search is unavailable right now.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Discover')),
    body: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: TextField(controller: search, onChanged: find,
          decoration: InputDecoration(hintText: 'Search creators by username',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(onPressed: () {
              search.clear();
              setState(() => profiles = []);
            }, icon: const Icon(Icons.close))))),
      if (loading) const LinearProgressIndicator(),
      if (error != null) Padding(padding: const EdgeInsets.all(16), child: Text(error!)),
      Expanded(child: profiles.isEmpty
        ? Center(child: Text(search.text.isEmpty ? 'Find creators to follow.'
          : loading ? 'Searching…' : 'No creators found.'))
        : ListView.builder(itemCount: profiles.length, itemBuilder: (context, index) {
          final profile = profiles[index];
          final username = profile['username']?.toString() ?? 'creator';
          return ListTile(
            leading: CircleAvatar(
              backgroundImage: profile['photo_url'] is String
                ? NetworkImage(profile['photo_url'] as String) : null,
              child: profile['photo_url'] == null
                ? Text(username.isNotEmpty ? username[0].toUpperCase() : 'C') : null),
            title: Row(children: [
              Flexible(child: Text('@$username')),
              if (profile['verified_badge'] == true)
                const Padding(padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.verified, size: 16, color: Colors.lightBlueAccent)),
            ]),
            subtitle: Text(profile['full_name']?.toString().isNotEmpty == true
              ? profile['full_name'].toString()
              : (profile['followers_count']?.toString() ?? '0') + ' followers'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CreatorProfileScreen(profileId: profile['id'].toString()))),
          );
        })),
    ]),
  );
}

class CreatorProfileScreen extends StatefulWidget {
  const CreatorProfileScreen({super.key, required this.profileId});
  final String profileId;
  @override
  State<CreatorProfileScreen> createState() => _CreatorProfileScreenState();
}
class _CreatorProfileScreenState extends State<CreatorProfileScreen> {
  late Future<Map<String, dynamic>?> profile;
  bool following = false;
  bool followBusy = false;
  @override
  void initState() {
    super.initState();
    profile = PostService.instance.loadProfile(widget.profileId);
    _loadFollowing();
  }
  Future<void> _loadFollowing() async {
    try {
      final value = await PostService.instance.isFollowing(widget.profileId);
      if (mounted) setState(() => following = value);
    } catch (_) {}
  }
  Future<void> _toggleFollow(Map<String, dynamic> data) async {
    if (followBusy) return;
    setState(() => followBusy = true);
    try {
      final wasFollowing = following;
      await PostService.instance.toggleFollow(widget.profileId,
        following: wasFollowing, privateAccount: data['account_visibility'] == 'private');
      if (mounted) {
        setState(() => following = !wasFollowing);
        if (!wasFollowing && data['account_visibility'] == 'private') {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Follow request sent.')));
        }
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not update follow.')));
    } finally {
      if (mounted) setState(() => followBusy = false);
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Creator')),
    body: FutureBuilder<Map<String, dynamic>?>(
      future: profile,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final data = snapshot.data;
        if (data == null) return const Center(child: Text('Creator not found.'));
        final username = data['username']?.toString() ?? 'creator';
        return ListView(padding: const EdgeInsets.all(20), children: [
          CircleAvatar(radius: 42,
            backgroundImage: data['photo_url'] is String
              ? NetworkImage(data['photo_url'] as String) : null,
            child: data['photo_url'] == null
              ? Text(username.isNotEmpty ? username[0].toUpperCase() : 'C',
                  style: const TextStyle(fontSize: 28)) : null),
          const SizedBox(height: 12),
          Center(child: Text('@$username',
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold))),
          if ((data['full_name'] ?? '').toString().isNotEmpty)
            Center(child: Text(data['full_name'].toString())),
          const SizedBox(height: 18),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            _Stat(value: data['posts_count'], label: 'Posts'),
            _Stat(value: data['followers_count'], label: 'Followers'),
            _Stat(value: data['following_count'], label: 'Following'),
          ]),
          if ((data['bio'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 18), Text(data['bio'].toString(), textAlign: TextAlign.center),
          ],
          const SizedBox(height: 18),
          FilledButton(onPressed: followBusy ? null : () => _toggleFollow(data),
            child: Text(following ? 'Following' : 'Follow')),
        ]);
      },
    ),
  );
}
class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final dynamic value;
  final String label;
  @override
  Widget build(BuildContext context) => Column(children: [
    Text(value?.toString() ?? '0',
      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
    Text(label, style: const TextStyle(color: Colors.white60)),
  ]);
}
