import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/messaging_service.dart';
import 'videogram_call_screen.dart';
import 'package:video_player/video_player.dart';

class InboxScreen extends StatefulWidget {
  const InboxScreen({super.key});
  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  late Future<List<Map<String, dynamic>>> inbox;
  RealtimeChannel? channel;
  @override
  void initState() {
    super.initState();
    inbox = MessagingService.instance.loadInbox();
    channel = Supabase.instance.client.channel('videogram-inbox-${Supabase.instance.client.auth.currentUser!.id}')
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'messages',
        callback: (_) { if (mounted) setState(() => inbox = MessagingService.instance.loadInbox()); })
      .subscribe();
  }
  Future<void> refresh() async {
    final next = MessagingService.instance.loadInbox();
    setState(() => inbox = next);
    await next;
  }
  @override
  void dispose() {
    final active = channel;
    if (active != null) Supabase.instance.client.removeChannel(active);
    super.dispose();
  }

  String _subtitle(Map<String, dynamic> row) {
    final last = row['last_message_text']?.toString() ?? '';
    if (last.isNotEmpty) return last;
    switch (row['last_message_type']) {
      case 'photo': return 'Photo';
      case 'video': return 'Video';
      case 'voice': return 'Voice message';
      default: return 'Start a conversation';
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Messages'), actions: [
      IconButton(tooltip: 'New message', onPressed: () async {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const NewConversationScreen()));
        if (mounted) refresh();
      }, icon: const Icon(Icons.edit_square)),
    ]),
    body: RefreshIndicator(onRefresh: refresh, child: FutureBuilder<List<Map<String, dynamic>>>(
      future: inbox,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return ListView(children: const [SizedBox(height: 120), Center(child: Text('Could not load messages. Pull to retry.'))]);
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) return ListView(children: const [
          SizedBox(height: 120), Icon(Icons.forum_outlined, size: 56, color: Colors.white54),
          SizedBox(height: 12), Center(child: Text('Your conversations will appear here.')),
          SizedBox(height: 8), Center(child: Text('Tap the compose icon to message someone.', style: TextStyle(color: Colors.white54))),
        ]);
        return ListView.separated(itemCount: rows.length, separatorBuilder: (_, __) => const Divider(height: 1, indent: 76),
          itemBuilder: (context, index) {
            final row = rows[index];
            final participants = List<Map<String, dynamic>>.from(row['conversation_participants'] ?? []);
            final others = participants.where((p) => p['user_id'] != Supabase.instance.client.auth.currentUser!.id).toList();
            final name = row['type'] == 'group' ? (row['title'] ?? 'Group').toString()
                : (others.isEmpty ? 'Conversation' : (others.first['full_name']?.toString().isNotEmpty == true
                    ? others.first['full_name'].toString() : '@${others.first['username'] ?? 'user'}'));
            final unread = participants.where((p) => p['user_id'] == Supabase.instance.client.auth.currentUser!.id)
                .fold<int>(0, (sum, p) => sum + ((p['unread_count'] as num?)?.toInt() ?? 0));
            final photo = row['type'] == 'group' ? null : (others.isEmpty ? null : others.first['photo_url']);
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
              leading: CircleAvatar(radius: 25, backgroundImage: photo is String && photo.isNotEmpty ? NetworkImage(photo) : null,
                child: photo == null ? const Icon(Icons.person) : null),
              title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(_subtitle(row), maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: unread > 0 ? CircleAvatar(radius: 12, backgroundColor: const Color(0xFFFF3158),
                child: Text(unread > 9 ? '9+' : '$unread', style: const TextStyle(fontSize: 10, color: Colors.white))) : null,
              onTap: () async {
                await Navigator.push(context, MaterialPageRoute(builder: (_) => ConversationScreen(
                  conversationId: row['id'].toString(), title: name, participants: participants)));
                if (mounted) refresh();
              },
            );
          });
      },
    )),
  );
}

class NewConversationScreen extends StatefulWidget {
  const NewConversationScreen({super.key});
  @override
  State<NewConversationScreen> createState() => _NewConversationScreenState();
}

class _NewConversationScreenState extends State<NewConversationScreen> {
  final search = TextEditingController();
  final groupTitle = TextEditingController();
  List<Map<String, dynamic>> results = [];
  final selected = <String, Map<String, dynamic>>{};
  bool loading = false;
  bool groupMode = false;

  Future<void> findPeople(String value) async {
    setState(() => loading = true);
    try {
      final rows = await MessagingService.instance.searchPeople(value);
      if (mounted) setState(() => results = rows);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Search failed. Try again.')));
    } finally { if (mounted) setState(() => loading = false); }
  }

  Future<void> openPerson(Map<String, dynamic> person) async {
    try {
      final id = await MessagingService.instance.openDirect(person);
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ConversationScreen(
        conversationId: id, title: person['full_name']?.toString().isNotEmpty == true
          ? person['full_name'].toString() : '@${person['username']}', participants: [])));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not start chat: $error')));
    }
  }

  Future<void> createGroup() async {
    try {
      final id = await MessagingService.instance.createGroup(groupTitle.text, selected.values.toList());
      if (!mounted) return;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ConversationScreen(
        conversationId: id, title: groupTitle.text.trim().isEmpty ? 'New group' : groupTitle.text.trim(), participants: [])));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not create group: $error')));
    }
  }

  @override
  void dispose() { search.dispose(); groupTitle.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New message'), actions: [
      TextButton(onPressed: () => setState(() => groupMode = !groupMode),
        child: Text(groupMode ? 'Direct' : 'New group')),
    ]),
    body: Column(children: [
      if (groupMode) Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: TextField(controller: groupTitle, decoration: const InputDecoration(hintText: 'Group name (optional)', prefixIcon: Icon(Icons.group)))),
      Padding(padding: const EdgeInsets.all(16), child: TextField(controller: search,
        onChanged: findPeople, decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search username'))),
      if (groupMode && selected.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Align(alignment: Alignment.centerLeft, child: Text('${selected.length} selected'))),
      if (loading) const LinearProgressIndicator(),
      Expanded(child: ListView.builder(itemCount: results.length, itemBuilder: (context, index) {
        final person = results[index];
        final id = person['id'].toString();
        final chosen = selected.containsKey(id);
        return ListTile(
          leading: CircleAvatar(child: Text((person['username'] ?? 'V').toString().substring(0, 1).toUpperCase())),
          title: Text(person['full_name']?.toString().isNotEmpty == true ? person['full_name'].toString() : '@${person['username']}'),
          subtitle: Text('@${person['username']}'),
          trailing: groupMode ? Checkbox(value: chosen, onChanged: (value) => setState(() {
            if (value == true) { selected[id] = person; } else { selected.remove(id); }
          })) : const Icon(Icons.chevron_right),
          onTap: () => groupMode ? setState(() { if (chosen) { selected.remove(id); } else { selected[id] = person; } }) : openPerson(person),
        );
      })),
      if (groupMode) SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: SizedBox(width: double.infinity,
        child: FilledButton(onPressed: selected.isEmpty ? null : createGroup,
          child: Text('Create group (${selected.length})'))))),
    ]),
  );
}

class ConversationScreen extends StatefulWidget {
  const ConversationScreen({super.key, required this.conversationId, required this.title, required this.participants});
  final String conversationId;
  final String title;
  final List<Map<String, dynamic>> participants;
  @override
  State<ConversationScreen> createState() => _ConversationScreenState();
}

class _ConversationScreenState extends State<ConversationScreen> {
  final composer = TextEditingController();
  final scroll = ScrollController();
  final picker = ImagePicker();
  late Future<List<Map<String, dynamic>>> messages;
  RealtimeChannel? channel;
  bool sending = false;
  String get me => Supabase.instance.client.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    messages = MessagingService.instance.loadMessages(widget.conversationId);
    MessagingService.instance.markRead(widget.conversationId);
    channel = Supabase.instance.client.channel('videogram-chat-${widget.conversationId}')
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'messages',
        filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'conversation_id', value: widget.conversationId),
        callback: (_) { if (mounted) reload(); })
      .subscribe();
  }

  Future<void> reload() async {
    final next = MessagingService.instance.loadMessages(widget.conversationId);
    setState(() => messages = next);
    await next;
    await MessagingService.instance.markRead(widget.conversationId);
  }

  Future<void> send() async {
    final value = composer.text;
    if (value.trim().isEmpty || sending) return;
    composer.clear();
    setState(() => sending = true);
    try {
      await MessagingService.instance.sendText(widget.conversationId, value);
      await reload();
    } catch (error) {
      composer.text = value;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Message failed: $error')));
    } finally { if (mounted) setState(() => sending = false); }
  }

  Future<void> attach({required bool video}) async {
    final file = video ? await picker.pickVideo(source: ImageSource.gallery)
        : await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
    if (file == null) return;
    setState(() => sending = true);
    try {
      await MessagingService.instance.sendAttachment(widget.conversationId, file, video: video);
      await reload();
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload failed: $error')));
    } finally { if (mounted) setState(() => sending = false); }
  }

  Future<void> startCall({required bool video}) async {
    try {
      final members = await Supabase.instance.client.from('conversation_participants')
          .select('user_id, username, full_name').eq('conversation_id', widget.conversationId);
      final others = List<Map<String, dynamic>>.from(members)
          .where((p) => p['user_id'].toString() != me).toList();
      if (others.length != 1) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Calls are currently available in direct chats only.')));
        return;
      }
      final peer = others.first;
      final id = await MessagingService.instance.startCall(widget.conversationId,
          peer['user_id'].toString(), video: video);
      if (!mounted) return;
      await Navigator.push(context, MaterialPageRoute(builder: (_) => VideogramCallScreen(
        callId: id, isCaller: true, video: video,
        peerName: (peer['full_name']?.toString().isNotEmpty == true)
            ? peer['full_name'].toString() : '@${peer['username'] ?? 'user'}')));
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not start call: $error')));
    }
  }

  Future<void> react(String id) async {
    try { await MessagingService.instance.react(id, '❤️'); await reload(); }
    catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not react to message.'))); }
  }

  @override
  void dispose() {
    composer.dispose(); scroll.dispose();
    final active = channel;
    if (active != null) Supabase.instance.client.removeChannel(active);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis), actions: [\n      IconButton(tooltip: 'Audio call', onPressed: () => startCall(video: false), icon: const Icon(Icons.call)),\n      IconButton(tooltip: 'Video call', onPressed: () => startCall(video: true), icon: const Icon(Icons.videocam)),\n    ]),
    body: Column(children: [
      Expanded(child: FutureBuilder<List<Map<String, dynamic>>>(future: messages, builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError) return Center(child: Text('Could not load messages: ${snapshot.error}'));
        final rows = snapshot.data ?? [];
        if (rows.isEmpty) return const Center(child: Text('Say hello to start the conversation.'));
        return ListView.builder(controller: scroll, padding: const EdgeInsets.all(14), itemCount: rows.length,
          itemBuilder: (context, index) {
            final item = rows[index];
            final mine = item['sender_id'] == me;
            final body = item['body']?.toString() ?? '';
            final attachment = item['resolved_attachment_url']?.toString();
            final kind = item['type']?.toString() ?? 'text';
            return Align(alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
              child: GestureDetector(onDoubleTap: () => react(item['id'].toString()),
                child: Container(margin: const EdgeInsets.symmetric(vertical: 4), padding: const EdgeInsets.all(12),
                  constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .78),
                  decoration: BoxDecoration(color: mine ? const Color(0xFF81364A) : const Color(0xFF202633),
                    borderRadius: BorderRadius.circular(16)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (!mine) Text(item['profiles']?['username']?.toString() ?? '', style: const TextStyle(color: Colors.white70, fontSize: 11)),
                    if (attachment != null && attachment.isNotEmpty && kind == 'photo')
                      ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.network(attachment, width: 220, fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image))),
                    if (kind == 'video' && attachment != null && attachment.isNotEmpty) VideoAttachmentPlayer(url: attachment),\n                    if (kind == 'video' && (attachment == null || attachment.isEmpty)) const Text('Video is unavailable'),
                    if (body.isNotEmpty) Text(body),
                    Text(item['is_unsent'] == true ? 'Message removed' : '', style: const TextStyle(fontSize: 10, color: Colors.white54)),
                  ]),
                )),
            );
          });
      })),
      if (sending) const LinearProgressIndicator(minHeight: 2),
      SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(10, 8, 10, 8), child: Row(children: [
        IconButton(onPressed: sending ? null : () => attach(video: false), icon: const Icon(Icons.image_outlined)),
        IconButton(onPressed: sending ? null : () => attach(video: true), icon: const Icon(Icons.video_library_outlined)),
        Expanded(child: TextField(controller: composer, minLines: 1, maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Message...', contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12)))),
        IconButton(onPressed: sending ? null : send, icon: const Icon(Icons.send, color: Color(0xFFFF3158))),
      ]))),
    ]),
  );
}

class VideoAttachmentPlayer extends StatefulWidget {
  const VideoAttachmentPlayer({super.key, required this.url});
  final String url;
  @override
  State<VideoAttachmentPlayer> createState() => _VideoAttachmentPlayerState();
}
class _VideoAttachmentPlayerState extends State<VideoAttachmentPlayer> {
  late final VideoPlayerController controller;
  @override
  void initState() {
    super.initState();
    controller = VideoPlayerController.networkUrl(Uri.parse(widget.url))
      ..initialize().then((_) { if (mounted) setState(() {}); });
  }
  @override
  void dispose() { controller.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (!controller.value.isInitialized) return const SizedBox(width: 220, height: 130,
      child: Center(child: CircularProgressIndicator()));
    return SizedBox(width: 240, child: Column(children: [
      AspectRatio(aspectRatio: controller.value.aspectRatio, child: VideoPlayer(controller)),
      IconButton(onPressed: () { setState(() { controller.value.isPlaying ? controller.pause() : controller.play(); }); },
        icon: Icon(controller.value.isPlaying ? Icons.pause_circle : Icons.play_circle, size: 38)),
    ]));
  }
}
