import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

class PostService {
  PostService._();
  static final instance = PostService._();
  SupabaseClient get client => Supabase.instance.client;
  String get userId => client.auth.currentUser!.id;

  Future<List<Map<String, dynamic>>> loadFeed() async {
    final result = await client.from('posts')
      .select('id, author_id, caption, media_urls, media_storage_paths, media_type, like_count, comment_count, created_at, profiles!posts_author_id_fkey(username, photo_url, verified_badge)')
      .eq('status', 'active').order('created_at', ascending: false).limit(40);
    return _attachViewerLikes(List<Map<String, dynamic>>.from(result));
  }

  Future<List<Map<String, dynamic>>> _attachViewerLikes(List<Map<String, dynamic>> posts) async {
    if (posts.isEmpty) return posts;
    final ids = posts.map((post) => post['id'].toString()).toList();
    final likes = await client.from('post_likes').select('post_id')
      .eq('user_id', userId).inFilter('post_id', ids);
    final likedIds = likes.map((row) => row['post_id'].toString()).toSet();
    await Future.wait(posts.map((post) async {
      final media = List<dynamic>.from(post['media_urls'] ?? const []);
      final paths = List<dynamic>.from(post['media_storage_paths'] ?? const []);
      final source = media.isNotEmpty ? media : paths;
      post['media_urls'] = await Future.wait(source.map((item) async {
        final value = item?.toString() ?? '';
        if (value.isEmpty || value.startsWith('https://') || value.startsWith('http://')) {
          return value;
        }
        // New post media is private; signed URLs are issued only after the post audience RLS check.
        return await client.storage.from('VideogramPrivate').createSignedUrl(value, 900);
      }));
      post['viewer_liked'] = likedIds.contains(post['id'].toString());
    }));
    return posts;
  }

  Future<void> createTextPost(String caption) async {
    await client.from('posts').insert({
      'author_id': userId, 'caption': caption.trim(), 'media_type': 'text',
      'media_urls': <String>[], 'media_storage_paths': <String>[],
    });
  }

  Future<void> createPhotoPost({required String caption, required Uint8List bytes,
      required String extension, required String contentType}) async {
    final path = 'posts/$userId/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await client.storage.from('VideogramPrivate').uploadBinary(path, bytes,
      fileOptions: FileOptions(contentType: contentType, upsert: false));
    try {
      await client.from('posts').insert({
        'author_id': userId, 'caption': caption.trim(), 'media_type': 'photo',
        'media_urls': [path], 'media_storage_paths': [path],
      });
    } catch (_) {
      await client.storage.from('VideogramPrivate').remove([path]);
      rethrow;
    }
  }

  Future<void> toggleLike(String postId, bool liked) async {
    if (liked) {
      await client.from('post_likes').delete().eq('post_id', postId).eq('user_id', userId);
    } else {
      await client.from('post_likes').insert({'post_id': postId, 'user_id': userId});
    }
  }

  Future<List<Map<String, dynamic>>> loadComments(String postId) async {
    final rows = await client.from('post_comments')
      .select('id, post_id, author_id, body, created_at, profiles!post_comments_author_id_fkey(username, photo_url, verified_badge)')
      .eq('post_id', postId).eq('status', 'active')
      .order('created_at', ascending: true).limit(100);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> addComment(String postId, String body) async {
    await client.from('post_comments').insert({
      'post_id': postId, 'author_id': userId, 'body': body.trim(),
    });
  }

  Future<List<Map<String, dynamic>>> searchProfiles(String query) async {
    final clean = query.trim().replaceAll(RegExp(r'[%_,]'), '');
    if (clean.isEmpty) return [];
    final rows = await client.from('profiles')
      .select('id, username, full_name, bio, photo_url, verified_badge, account_visibility, followers_count, posts_count')
      .eq('account_status', 'active').ilike('full_name', '%$clean%')
      .neq('id', userId).order('followers_count', ascending: false).limit(30);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> loadPeopleYouMayKnow() async {
    final ownFollowing = await client.from('follows').select('following_id')
      .eq('follower_id', userId).eq('status', 'accepted').limit(500);
    final followingIds = ownFollowing.map((row) => row['following_id'].toString()).toSet();
    if (followingIds.isEmpty) {
      final profiles = await client.from('profiles')
        .select('id, username, full_name, bio, photo_url, verified_badge, account_visibility, followers_count, posts_count')
        .eq('account_status', 'active').neq('id', userId)
        .order('followers_count', ascending: false).limit(15);
      return List<Map<String, dynamic>>.from(profiles);
    }
    final mutualNetwork = await client.from('follows').select('follower_id')
      .inFilter('following_id', followingIds.toList()).eq('status', 'accepted')
      .neq('follower_id', userId).limit(500);
    final candidateIds = mutualNetwork.map((row) => row['follower_id'].toString())
      .where((id) => id != userId && !followingIds.contains(id)).toSet().toList();
    if (candidateIds.isEmpty) return [];
    final profiles = await client.from('profiles')
      .select('id, username, full_name, bio, photo_url, verified_badge, account_visibility, followers_count, posts_count')
      .eq('account_status', 'active').inFilter('id', candidateIds)
      .order('followers_count', ascending: false).limit(20);
    return List<Map<String, dynamic>>.from(profiles);
  }

  Future<String?> followStatus(String targetId) async {
    final row = await client.from('follows').select('status')
      .eq('follower_id', userId).eq('following_id', targetId).maybeSingle();
    return row?['status']?.toString();
  }

  Future<bool> isFollowing(String targetId) async =>
      await followStatus(targetId) == 'accepted';

  Future<void> toggleFollow(String targetId, {required bool following,
      required bool privateAccount}) async {
    if (following) {
      await client.from('follows').delete()
        .eq('follower_id', userId).eq('following_id', targetId);
    } else {
      await client.from('follows').insert({
        'follower_id': userId, 'following_id': targetId,
        'status': privateAccount ? 'pending' : 'accepted',
      });
    }
  }

  Future<List<Map<String, dynamic>>> loadFollowers(String profileId) async {
    final rows = await client.from('follows')
      .select('follower_id,created_at,profiles!follows_follower_id_fkey(id,username,full_name,photo_url,verified_badge)')
      .eq('following_id', profileId).eq('status', 'accepted')
      .order('created_at', ascending: false).limit(100);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<List<Map<String, dynamic>>> loadFollowing(String profileId) async {
    final rows = await client.from('follows')
      .select('following_id,created_at,profiles!follows_following_id_fkey(id,username,full_name,photo_url,verified_badge)')
      .eq('follower_id', profileId).eq('status', 'accepted')
      .order('created_at', ascending: false).limit(100);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<Map<String, dynamic>?> loadProfile(String profileId) async {
    return await client.from('profiles')
      .select('id, username, full_name, bio, website, photo_url, account_visibility, verified_badge, followers_count, following_count, posts_count')
      .eq('id', profileId).maybeSingle();
  }

  Future<List<Map<String, dynamic>>> loadUserPosts(String profileId) async {
    final rows = await client.from('posts')
      .select('id, author_id, caption, media_urls, media_storage_paths, media_type, like_count, comment_count, created_at, profiles!posts_author_id_fkey(username, photo_url, verified_badge)')
      .eq('author_id', profileId).eq('status', 'active')
      .order('created_at', ascending: false).limit(60);
    return _attachViewerLikes(List<Map<String, dynamic>>.from(rows));
  }

  Future<String> uploadProfilePhoto(Uint8List bytes, {required String extension}) async {
    final ext = extension.toLowerCase() == 'png' ? 'png' : 'jpg';
    final path = 'avatars/$userId/profile.$ext';
    await client.storage.from('Videogram').uploadBinary(path, bytes,
      fileOptions: FileOptions(contentType: ext == 'png' ? 'image/png' : 'image/jpeg', upsert: true));
    final url = client.storage.from('Videogram').getPublicUrl(path);
    await client.from('profiles').update({'photo_url': url}).eq('id', userId);
    return url;
  }

  Future<void> updateProfile({required String username, required String fullName,
      required String bio, required String website, required String visibility}) async {
    await client.from('profiles').update({
      'username': username.trim(), 'full_name': fullName.trim(),
      'bio': bio.trim(), 'website': website.trim().isEmpty ? null : website.trim(),
      'account_visibility': visibility,
    }).eq('id', userId);
  }

  Future<List<Map<String, dynamic>>> loadActivity() async {
    final rows = await client.from('notifications')
      .select('id, actor_id, actor_name, type, title, body, data, is_read, created_at')
      .eq('recipient_id', userId).order('created_at', ascending: false).limit(60);
    return List<Map<String, dynamic>>.from(rows);
  }
}
