import 'package:flutter/material.dart';
import '../services/media_service.dart';
import '../services/post_service.dart';

class CloseFriendsScreen extends StatefulWidget {
  const CloseFriendsScreen({super.key});
  @override
  State<CloseFriendsScreen> createState() => _CloseFriendsScreenState();
}
class _CloseFriendsScreenState extends State<CloseFriendsScreen> {
  late Future<List<Map<String, dynamic>>> friends;
  final search = TextEditingController();
  List<Map<String, dynamic>> results = [];
  bool searching = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    friends = MediaService.instance.loadCloseFriends();
  }
  @override
  void dispose() { search.dispose(); super.dispose(); }

  Future<void> reload() async {
    final next = MediaService.instance.loadCloseFriends();
    setState(() => friends = next);
    await next;
  }

  Future<void> find(String value) async {
    if (value.trim().isEmpty) {
      setState(() => results = []);
      return;
    }
    setState(() => searching = true);
    try {
      final rows = await PostService.instance.searchProfiles(value);
      if (mounted) setState(() => results = rows);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Creator search is unavailable.')));
    } finally {
      if (mounted) setState(() => searching = false);
    }
  }

  Future<void> add(String id) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await MediaService.instance.addCloseFriend(id);
      search.clear();
      setState(() => results = []);
      await reload();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not add this creator.')));
    } finally { if (mounted) setState(() => busy = false); }
  }

  Future<void> remove(String id) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await MediaService.instance.removeCloseFriend(id);
      await reload();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not remove this creator.')));
    } finally { if (mounted) setState(() => busy = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Close friends')),
    body: Column(children: [
      Padding(padding: const EdgeInsets.all(16), child: TextField(
        controller: search, onChanged: find,
        decoration: const InputDecoration(
          hintText: 'Search creators to add',
          prefixIcon: Icon(Icons.search),
        ),
      )),
      if (searching) const LinearProgressIndicator(),
      if (results.isNotEmpty)
        SizedBox(height: 180, child: ListView.builder(
          itemCount: results.length,
          itemBuilder: (context, index) {
            final profile = results[index];
            final username = profile['username']?.toString() ?? 'creator';
            return ListTile(
              leading: CircleAvatar(child: Text(username.isNotEmpty ? username[0].toUpperCase() : 'C')),
              title: Text('@$username'),
              trailing: IconButton(onPressed: busy ? null : () => add(profile['id'].toString()),
                icon: const Icon(Icons.person_add_alt_1)),
            );
          },
        )),
      const Divider(),
      const ListTile(title: Text('Your close friends',
        style: TextStyle(fontWeight: FontWeight.bold))),
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(
        future: friends,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) return Center(child: TextButton(
            onPressed: reload, child: const Text('Could not load list. Retry')));
          final rows = snapshot.data ?? [];
          if (rows.isEmpty) return const Center(child: Text('Add creators to share close-friends stories with them.'));
          return ListView.builder(itemCount: rows.length, itemBuilder: (context, index) {
            final row = rows[index];
            final profile = row['profiles'] as Map<String, dynamic>? ?? {};
            final username = profile['username']?.toString() ?? 'creator';
            return ListTile(
              leading: CircleAvatar(child: Text(username.isNotEmpty ? username[0].toUpperCase() : 'C')),
              title: Text('@$username'),
              subtitle: Text(profile['full_name']?.toString() ?? ''),
              trailing: IconButton(onPressed: busy ? null : () => remove(row['friend_id'].toString()),
                icon: const Icon(Icons.remove_circle_outline)),
            );
          });
        },
      )),
    ]),
  );
}
