import 'package:flutter/material.dart';
import '../services/post_service.dart';
import 'tournament_hub_screen.dart';
import 'creator_financial_screens.dart';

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
  bool loadingSuggestions = true;
  @override
  void initState() { super.initState(); loadSuggestions(); }
  Future<void> loadSuggestions() async {
    if (mounted) setState(() => loadingSuggestions = true);
    try {
      final result = await PostService.instance.loadPeopleYouMayKnow();
      if (mounted && search.text.trim().isEmpty) setState(() => profiles = result);
    } catch (_) {
      if (mounted) setState(() => error = 'People suggestions are unavailable right now.');
    } finally { if (mounted) setState(() => loadingSuggestions = false); }
  }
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
      Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Container(
        decoration: BoxDecoration(gradient: const LinearGradient(colors: [Color(0xFF272B3B), Color(0xFF171A24)]), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFF343747))),
        child: ListTile(
          leading: const CircleAvatar(backgroundColor: Color(0xFFFF3158), child: Icon(Icons.sports_esports, color: Colors.white)),
          title: const Text('eFootball Tournament Hub', style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: const Text('Join competitions · Track your matches', style: TextStyle(color: Colors.white60, fontSize: 12)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TournamentHubScreen())),
        ),
      )),
      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: TextField(controller: search, onChanged: (value) {
          if (value.trim().isEmpty) { loadSuggestions(); } else { find(value); }
        },
          decoration: InputDecoration(hintText: 'Search people by real name',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: IconButton(onPressed: () {
              search.clear();
              setState(() => profiles = []);
              loadSuggestions();
            }, icon: const Icon(Icons.close))))),
      if (loading) const LinearProgressIndicator(),
      if (error != null) Padding(padding: const EdgeInsets.all(16), child: Text(error!)),
      Expanded(child: profiles.isEmpty
        ? Center(child: Text(search.text.isEmpty
          ? (loadingSuggestions ? 'Finding people you may know…' : 'No people to suggest yet.')
          : loading ? 'Searching…' : 'No people found by that name.'))
        : ListView.builder(itemCount: profiles.length + (search.text.trim().isEmpty ? 1 : 0), itemBuilder: (context, index) {
          if (search.text.trim().isEmpty && index == 0) return const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text('People you may know', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)));
          final profile = profiles[index - (search.text.trim().isEmpty ? 1 : 0)];
          final username = profile['username']?.toString() ?? 'creator';
          final fullName = profile['full_name']?.toString().trim() ?? '';
          return ListTile(
            leading: CircleAvatar(
              backgroundImage: profile['photo_url'] is String
                ? NetworkImage(profile['photo_url'] as String) : null,
              child: profile['photo_url'] == null
                ? Text(username.isNotEmpty ? username[0].toUpperCase() : 'C') : null),
            title: Row(children: [
              Flexible(child: Text(fullName.isNotEmpty ? fullName : '@$username')),
              if (profile['verified_badge'] == true)
                const Padding(padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.verified, size: 16, color: Colors.lightBlueAccent)),
            ]),
            subtitle: Text('@$username · ' + (profile['followers_count']?.toString() ?? '0') + ' followers'),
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
  bool followRequested = false;
  bool followBusy = false;
  @override
  void initState() {
    super.initState();
    profile = PostService.instance.loadProfile(widget.profileId);
    _loadFollowing();
  }
  Future<void> _loadFollowing() async {
    try {
      final value = await PostService.instance.followStatus(widget.profileId);
      if (mounted) setState(() {
        following = value == 'accepted';
        followRequested = value == 'pending';
      });
    } catch (_) {}
  }
  Future<void> _toggleFollow(Map<String, dynamic> data) async {
    if (followBusy) return;
    setState(() => followBusy = true);
    try {
      final hadEdge = following || followRequested;
      final wasRequest = followRequested;
      await PostService.instance.toggleFollow(widget.profileId,
        following: hadEdge, privateAccount: data['account_visibility'] == 'private');
      if (mounted) {
        final isPrivate = data['account_visibility'] == 'private';
        setState(() {
          following = !hadEdge && !isPrivate;
          followRequested = !hadEdge && isPrivate;
        });
        if (!hadEdge && isPrivate) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Follow request sent.')));
        } else if (hadEdge) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(wasRequest ? 'Follow request cancelled.' : 'Unfollowed.')));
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
            _Stat(value: data['followers_count'], label: 'Followers', onTap: () =>
              showModalBottomSheet<void>(context: context, isScrollControlled: true,
                builder: (_) => FollowListSheet(profileId: widget.profileId, following: false))),
            _Stat(value: data['following_count'], label: 'Following', onTap: () =>
              showModalBottomSheet<void>(context: context, isScrollControlled: true,
                builder: (_) => FollowListSheet(profileId: widget.profileId, following: true))),
          ]),
          if ((data['bio'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 18), Text(data['bio'].toString(), textAlign: TextAlign.center),
          ],
          const SizedBox(height: 18),
          FilledButton(onPressed: followBusy ? null : () => _toggleFollow(data),
            child: Text(following ? 'Following' : followRequested ? 'Requested · Cancel' : 'Follow')),
          const SizedBox(height: 8),
          OutlinedButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => GiftStoreScreen(recipientUid: widget.profileId, recipientName: username))),
            icon: const Icon(Icons.card_giftcard_outlined), label: const Text('Send gift')),
        ]);
      },
    ),
  );
}
class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label, this.onTap});
  final dynamic value;
  final String label;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap, borderRadius: BorderRadius.circular(12),
    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(children: [
        Text(value?.toString() ?? '0',
          style: const TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: const TextStyle(color: Colors.white60)),
          if (onTap != null) const Icon(Icons.chevron_right, size: 14, color: Colors.white38),
        ]),
      ])),
  );
}

class FollowListSheet extends StatefulWidget {
  const FollowListSheet({super.key, required this.profileId, required this.following});
  final String profileId;
  final bool following;
  @override
  State<FollowListSheet> createState() => _FollowListSheetState();
}

class _FollowListSheetState extends State<FollowListSheet> {
  late Future<List<Map<String, dynamic>>> future;
  @override
  void initState() {
    super.initState();
    future = widget.following
      ? PostService.instance.loadFollowing(widget.profileId)
      : PostService.instance.loadFollowers(widget.profileId);
  }
  @override
  Widget build(BuildContext context) => SafeArea(child: SizedBox(
    height: MediaQuery.sizeOf(context).height * .72,
    child: Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
        child: Row(children: [
          Expanded(child: Text(widget.following ? 'Following' : 'Followers',
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800))),
          IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
        ])),
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(future: future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError) return const Center(child: Text('Could not load this list.'));
          final rows = snapshot.data ?? [];
          if (rows.isEmpty) return Center(child: Text(widget.following ? 'Not following anyone yet.' : 'No followers yet.'));
          return ListView.builder(itemCount: rows.length, itemBuilder: (context, index) {
            final row = rows[index];
            final profile = row['profiles'] as Map<String, dynamic>? ?? {};
            final username = profile['username']?.toString() ?? 'creator';
            return ListTile(
              leading: CircleAvatar(
                backgroundImage: profile['photo_url'] is String ? NetworkImage(profile['photo_url'] as String) : null,
                child: profile['photo_url'] == null ? Text(username.isNotEmpty ? username[0].toUpperCase() : 'C') : null),
              title: Row(children: [
                Flexible(child: Text('@$username')),
                if (profile['verified_badge'] == true) const Padding(
                  padding: EdgeInsets.only(left: 4), child: Icon(Icons.verified, size: 16, color: Colors.lightBlueAccent)),
              ]),
              subtitle: Text(profile['full_name']?.toString() ?? ''),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                final id = profile['id']?.toString();
                if (id == null) return;
                Navigator.pop(context);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => CreatorProfileScreen(profileId: id)));
              },
            );
          });
        })),
    ]),
  ));
}
