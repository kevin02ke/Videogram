import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MessagingService {
  MessagingService._();
  static final instance = MessagingService._();
  SupabaseClient get client => Supabase.instance.client;
  String get userId => client.auth.currentUser!.id;

  String _id() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Future<List<Map<String, dynamic>>> searchPeople(String query) async {
    final q = query.trim().replaceAll(RegExp(r'[%_,]'), '');
    if (q.isEmpty) return [];
    final rows = await client.from('profiles')
        .select('id, username, full_name, photo_url, account_visibility')
        .eq('account_status', 'active').neq('id', userId)
        .ilike('username', '%$q%').limit(25);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> loadInbox() async {
    final memberships = await client.from('conversation_participants')
        .select('conversation_id, unread_count, request_state')
        .eq('user_id', userId).eq('request_state', 'accepted');
    final ids = memberships.map((e) => e['conversation_id'].toString()).toList();
    if (ids.isEmpty) return [];
    final rows = await client.from('conversations')
        .select('id, type, title, last_message_text, last_message_type, last_message_at, last_message_sender_id, participant_uids, conversation_participants(user_id, username, full_name, photo_url, unread_count, request_state)')
        .inFilter('id', ids).order('last_message_at', ascending: false, nullsFirst: false).limit(80);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<String> openDirect(Map<String, dynamic> person) async {
    final targetId = person['id'].toString();
    final existing = await client.from('conversations').select('id, participant_uids')
        .eq('type', 'direct').contains('participant_uids', [userId, targetId]).limit(10);
    for (final row in existing) {
      final participants = List<String>.from(row['participant_uids'] ?? []);
      if (participants.length == 2 && participants.contains(userId) && participants.contains(targetId)) {
        return row['id'].toString();
      }
    }
    final me = await client.from('profiles').select('username, full_name, photo_url').eq('id', userId).single();
    final conversationId = _id();
    await client.from('conversations').insert({
      'id': conversationId, 'type': 'direct', 'participant_uids': [userId, targetId],
      'created_by': userId,
    });
    await client.from('conversation_participants').insert([
      {'conversation_id': conversationId, 'user_id': userId,
       'username': me['username'] ?? '', 'full_name': me['full_name'] ?? '', 'photo_url': me['photo_url']},
      {'conversation_id': conversationId, 'user_id': targetId,
       'username': person['username'] ?? '', 'full_name': person['full_name'] ?? '', 'photo_url': person['photo_url']},
    ]);
    return conversationId;
  }

  Future<String> createGroup(String title, List<Map<String, dynamic>> people) async {
    if (people.isEmpty) throw Exception('Choose at least one person.');
    final me = await client.from('profiles').select('username, full_name, photo_url').eq('id', userId).single();
    final all = <Map<String, dynamic>>[
      {'id': userId, ...me},
      ...people,
    ];
    final ids = all.map((p) => p['id'].toString()).toList();
    final conversationId = _id();
    await client.from('conversations').insert({
      'id': conversationId, 'type': 'group', 'title': title.trim().isEmpty ? 'New group' : title.trim(),
      'participant_uids': ids, 'admin_uids': [userId], 'created_by': userId,
    });
    await client.from('conversation_participants').insert(all.map((p) => {
      'conversation_id': conversationId, 'user_id': p['id'],
      'username': p['username'] ?? '', 'full_name': p['full_name'] ?? '',
      'photo_url': p['photo_url'], 'role': p['id'] == userId ? 'admin' : 'member',
    }).toList());
    return conversationId;
  }

  Future<List<Map<String, dynamic>>> loadMessages(String conversationId) async {
    final rows = await client.from('messages')
        .select('id, conversation_id, sender_id, type, body, attachment_storage_path, attachment_url, attachment_name, attachment_mime_type, attachment_size_bytes, is_edited, is_unsent, created_at, profiles!messages_sender_id_fkey(username, photo_url)')
        .eq('conversation_id', conversationId).order('created_at', ascending: false).limit(100);
    final messages = List<Map<String, dynamic>>.from(rows);
    for (final message in messages) {
      final path = message['attachment_storage_path'];
      if (path is String && path.isNotEmpty) {
        try {
          message['resolved_attachment_url'] = await client.storage.from('VideogramPrivate')
              .createSignedUrl(path, 3600);
        } catch (_) {
          message['resolved_attachment_url'] = null;
        }
      }
    }
    return messages.reversed.toList();
  }

  Future<void> sendText(String conversationId, String text) async {
    final body = text.trim();
    if (body.isEmpty) return;
    await client.from('messages').insert({
      'id': _id(), 'conversation_id': conversationId, 'sender_id': userId,
      'type': 'text', 'body': body,
    });
  }

  Future<void> sendVoiceNote(String conversationId, String localPath) async {
    final file = File(localPath);
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) throw Exception('Recording is empty.');
    final path = 'messages/$conversationId/$userId/${DateTime.now().microsecondsSinceEpoch}.m4a';
    await client.storage.from('VideogramPrivate').uploadBinary(path, Uint8List.fromList(bytes),
        fileOptions: const FileOptions(contentType: 'audio/mp4', upsert: false));
    try {
      await client.from('messages').insert({
        'id': _id(), 'conversation_id': conversationId, 'sender_id': userId,
        'type': 'voice', 'body': '',
        'attachment_storage_path': path, 'attachment_name': 'voice_note.m4a',
        'attachment_mime_type': 'audio/mp4', 'attachment_size_bytes': bytes.length,
      });
    } catch (_) {
      await client.storage.from('VideogramPrivate').remove([path]);
      rethrow;
    }
  }

  Future<void> sendAttachment(String conversationId, XFile file, {required bool video}) async {
    final bytes = await file.readAsBytes();
    final name = file.name.isEmpty ? 'attachment' : file.name;
    final extension = name.contains('.') ? name.split('.').last.toLowerCase() : (video ? 'mp4' : 'jpg');
    final mime = video ? 'video/mp4' : (extension == 'png' ? 'image/png' : 'image/jpeg');
    final path = 'messages/$conversationId/$userId/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await client.storage.from('VideogramPrivate').uploadBinary(path, Uint8List.fromList(bytes),
        fileOptions: FileOptions(contentType: mime, upsert: false));
    try {
      await client.from('messages').insert({
        'id': _id(), 'conversation_id': conversationId, 'sender_id': userId,
        'type': video ? 'video' : 'photo', 'body': '',
        'attachment_storage_path': path, 'attachment_name': name,
        'attachment_mime_type': mime, 'attachment_size_bytes': bytes.length,
      });
    } catch (_) {
      await client.storage.from('VideogramPrivate').remove([path]);
      rethrow;
    }
  }

  Future<void> markRead(String conversationId) async {
    await client.from('conversation_participants').update({
      'unread_count': 0, 'last_read_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('conversation_id', conversationId).eq('user_id', userId);
  }

  Future<void> react(String messageId, String reaction) async {
    final existing = await client.from('message_reactions').select('reaction')
        .eq('message_id', messageId).eq('user_id', userId).maybeSingle();
    if (existing?['reaction'] == reaction) {
      await client.from('message_reactions').delete()
          .eq('message_id', messageId).eq('user_id', userId);
    } else {
      await client.from('message_reactions').upsert({
        'message_id': messageId, 'user_id': userId, 'reaction': reaction,
      });
    }
  }

  Future<String> startCall(String conversationId, String calleeId, {required bool video}) async {
    final id = _id();
    await client.from('calls').insert({
      'id': id, 'conversation_id': conversationId, 'caller_id': userId,
      'callee_id': calleeId, 'participant_uids': [userId, calleeId],
      'media_type': video ? 'video' : 'audio', 'status': 'ringing',
    });
    return id;
  }

  Future<void> sendCallSignal(String callId, String type, Map<String, dynamic> payload) async {
    await client.from('call_signals').insert({
      'id': _id(), 'call_id': callId, 'sender_id': userId,
      'type': type, 'payload': jsonEncode(payload),
    });
  }
}
