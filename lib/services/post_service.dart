import 'package:supabase_flutter/supabase_flutter.dart';

class PostService {
  PostService._();
  static final instance = PostService._();
  SupabaseClient get client => Supabase.instance.client;

  Future<List<Map<String, dynamic>>> loadFeed() async {
    final result = await client.from('posts')
      .select('id, author_id, caption, media_urls, media_type, like_count, comment_count, created_at, profiles(username, photo_url, verified_badge)')
      .eq('status', 'active').order('created_at', ascending: false).limit(30);
    return List<Map<String, dynamic>>.from(result);
  }

  Future<void> createTextPost(String caption) async {
    final user = client.auth.currentUser!;
    await client.from('posts').insert({
      'author_id': user.id,
      'caption': caption.trim(),
      'media_type': 'text',
      'media_urls': <String>[],
      'media_storage_paths': <String>[],
    });
  }

  Future<void> createPhotoPost({required String caption, required List<int> bytes, required String extension, required String contentType}) async {
    final user = client.auth.currentUser!;
    final path = 'posts/${user.id}/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await client.storage.from('Videogram').uploadBinary(
      path,
      bytes as dynamic,
      fileOptions: FileOptions(contentType: contentType, upsert: false),
    );
    final url = client.storage.from('Videogram').getPublicUrl(path);
    try {
      await client.from('posts').insert({
        'author_id': user.id,
        'caption': caption.trim(),
        'media_type': 'photo',
        'media_urls': [url],
        'media_storage_paths': [path],
      });
    } catch (_) {
      await client.storage.from('Videogram').remove([path]);
      rethrow;
    }
  }

  Future<void> toggleLike(String postId, bool liked) async {
    final userId = client.auth.currentUser!.id;
    if (liked) {
      await client.from('post_likes').delete().eq('post_id', postId).eq('user_id', userId);
    } else {
      await client.from('post_likes').insert({'post_id': postId, 'user_id': userId});
    }
  }
}
