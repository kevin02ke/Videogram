import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MediaService {
  MediaService._();
  static final instance = MediaService._();
  static const bucket = 'VideogramPrivate';
  SupabaseClient get client => Supabase.instance.client;
  String get userId => client.auth.currentUser!.id;

  Future<Map<String, dynamic>> _creator() async {
    final row = await client.from('profiles')
      .select('id, username, full_name, photo_url, account_visibility')
      .eq('id', userId).single();
    return Map<String, dynamic>.from(row);
  }

  String _extension(XFile file, String fallback) {
    final name = file.name;
    final dot = name.lastIndexOf('.');
    return dot > -1 && dot < name.length - 1
      ? name.substring(dot + 1).toLowerCase() : fallback;
  }

  String _contentType(String ext, {required bool video}) {
    if (!video) {
      if (ext == 'png') return 'image/png';
      if (ext == 'webp') return 'image/webp';
      return 'image/jpeg';
    }
    if (ext == 'mov') return 'video/quicktime';
    if (ext == 'webm') return 'video/webm';
    return 'video/mp4';
  }

  Future<String> _upload(XFile file, String folder, {required bool video}) async {
    final bytes = await file.readAsBytes();
    if (bytes.length > 50 * 1024 * 1024) {
      throw Exception('File exceeds the 50 MB upload limit.');
    }
    final ext = _extension(file, video ? 'mp4' : 'jpg');
    final path = '$folder/$userId/${DateTime.now().microsecondsSinceEpoch}.$ext';
    await client.storage.from(bucket).uploadBinary(path, bytes,
      fileOptions: FileOptions(contentType: _contentType(ext, video: video), upsert: false));
    return path;
  }

  Future<String> signedUrl(String path) =>
    client.storage.from(bucket).createSignedUrl(path, 3600);


  Future<List<Map<String, dynamic>>> loadCloseFriends() async {
    final rows = await client.from('close_friends')
      .select('friend_id, profiles!close_friends_friend_id_fkey(id, username, full_name, photo_url)')
      .eq('owner_id', userId).order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> addCloseFriend(String friendId) async {
    await client.from('close_friends').insert({'owner_id': userId, 'friend_id': friendId});
  }

  Future<void> removeCloseFriend(String friendId) async {
    await client.from('close_friends').delete()
      .eq('owner_id', userId).eq('friend_id', friendId);
  }

  Future<void> createStory({required XFile file, required bool video,
      String? caption, String audience = 'followers'}) async {
    final creator = await _creator();
    final path = await _upload(file, 'stories', video: video);
    final id = 'story-${userId}-${DateTime.now().microsecondsSinceEpoch}';
    try {
      await client.from('stories').insert({
        'id': id, 'author_id': userId,
        'author_username': creator['username'],
        'author_full_name': creator['full_name'] ?? '',
        'author_photo_url': creator['photo_url'],
        'author_visibility': creator['account_visibility'] ?? 'public',
        'media_url': path, 'storage_path': path,
        'media_type': video ? 'video' : 'photo',
        'duration_ms': video ? 15000 : 5000,
        'caption': (caption ?? '').trim().isEmpty ? null : caption!.trim(),
        'audience_type': audience, 'status': 'active',
        'processing_status': 'ready',
        'expires_at': DateTime.now().toUtc().add(const Duration(hours: 24)).toIso8601String(),
      });
    } catch (_) {
      await client.storage.from(bucket).remove([path]);
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> loadStories() async {
    final rows = await client.from('stories').select('*')
      .eq('status', 'active')
      .gt('expires_at', DateTime.now().toUtc().toIso8601String())
      .order('created_at', ascending: true).limit(150);
    final stories = List<Map<String, dynamic>>.from(rows);
    await Future.wait(stories.map((story) async {
      story['signed_media_url'] = await signedUrl(story['storage_path'].toString());
    }));
    return stories;
  }

  Future<void> recordStoryView(String storyId, String authorId) async {
    if (authorId == userId) return;
    try {
      await client.from('story_views').insert({'story_id': storyId, 'viewer_id': userId});
    } on PostgrestException catch (error) {
      if (error.code != '23505') rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> loadStoryViewers(String storyId) async {
    final rows = await client.from('story_views')
      .select('viewer_id, viewed_at, profiles(username, photo_url)')
      .eq('story_id', storyId).order('viewed_at', ascending: false).limit(100);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> deleteStory(Map<String, dynamic> story) async {
    await client.from('stories').delete().eq('id', story['id']).eq('author_id', userId);
    await client.storage.from(bucket).remove([story['storage_path'].toString()]);
  }

  Future<void> createReel({required XFile file, required String caption,
      required List<String> hashtags, bool allowDownloads = true}) async {
    final creator = await _creator();
    final path = await _upload(file, 'reels', video: true);
    final id = 'reel-${userId}-${DateTime.now().microsecondsSinceEpoch}';
    try {
      await client.from('reels').insert({
        'id': id, 'author_id': userId,
        'author_username': creator['username'],
        'author_full_name': creator['full_name'] ?? '',
        'author_photo_url': creator['photo_url'],
        'author_visibility': creator['account_visibility'] ?? 'public',
        'caption': caption.trim(), 'video_url': path, 'storage_path': path,
        'duration_ms': 0, 'hashtags': hashtags, 'visibility': 'public',
        'allow_downloads': allowDownloads,
        'status': 'active', 'processing_status': 'ready',
      });
    } catch (_) {
      await client.storage.from(bucket).remove([path]);
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> loadReels() async {
    final rows = await client.from('reels').select('*')
      .eq('status', 'active').eq('processing_status', 'ready')
      .order('created_at', ascending: false).limit(80);
    final reels = List<Map<String, dynamic>>.from(rows);
    final liked = await client.from('reel_likes').select('reel_id').eq('user_id', userId);
    final likedIds = liked.map((row) => row['reel_id'].toString()).toSet();
    await Future.wait(reels.map((reel) async {
      reel['viewer_liked'] = likedIds.contains(reel['id'].toString());
      reel['signed_video_url'] = await signedUrl(reel['storage_path'].toString());
    }));
    return reels;
  }

  Future<void> toggleReelLike(String reelId, bool wasLiked) async {
    if (wasLiked) {
      await client.from('reel_likes').delete().eq('reel_id', reelId).eq('user_id', userId);
    } else {
      await client.from('reel_likes').insert({'reel_id': reelId, 'user_id': userId});
    }
  }

  Future<List<Map<String, dynamic>>> loadReelComments(String reelId) async {
    final rows = await client.from('reel_comments')
      .select('id, reel_id, author_id, body, created_at, profiles(username, photo_url)')
      .eq('reel_id', reelId).eq('status', 'active')
      .order('created_at', ascending: true).limit(100);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> addReelComment(String reelId, String body) async {
    await client.from('reel_comments').insert({
      'id': 'comment-${userId}-${DateTime.now().microsecondsSinceEpoch}',
      'reel_id': reelId, 'author_id': userId, 'body': body.trim(),
    });
  }
}
