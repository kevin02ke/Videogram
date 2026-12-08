import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/post_service.dart';

class CreatePostScreen extends StatefulWidget {
  const CreatePostScreen({super.key, this.onPublished});
  final VoidCallback? onPublished;
  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}
class _CreatePostScreenState extends State<CreatePostScreen> {
  final caption = TextEditingController();
  final picker = ImagePicker();
  XFile? image;
  bool busy = false;
  String? error;
  @override
  void dispose() { caption.dispose(); super.dispose(); }

  Future<void> chooseImage() async {
    final selected = await picker.pickImage(source: ImageSource.gallery, imageQuality: 88, maxWidth: 2000);
    if (selected != null && mounted) setState(() { image = selected; error = null; });
  }

  Future<void> publish() async {
    if (caption.text.trim().isEmpty && image == null) {
      setState(() => error = 'Write a caption or choose a photo first.');
      return;
    }
    setState(() { busy = true; error = null; });
    try {
      if (image == null) {
        await PostService.instance.createTextPost(caption.text);
      } else {
        final file = image!;
        final ext = file.name.contains('.') ? file.name.split('.').last.toLowerCase() : 'jpg';
        final type = ext == 'png' ? 'image/png' : (ext == 'webp' ? 'image/webp' : 'image/jpeg');
        await PostService.instance.createPhotoPost(
          caption: caption.text,
          bytes: await file.readAsBytes(),
          extension: ext,
          contentType: type,
        );
      }
      if (!mounted) return;
      caption.clear();
      setState(() => image = null);
      widget.onPublished?.call();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Your post has been published.')));
    } catch (_) {
      if (mounted) setState(() => error = 'Publishing failed. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Create post')),
    body: ListView(padding: const EdgeInsets.all(18), children: [
      TextField(controller: caption, maxLines: 5, maxLength: 2200,
        decoration: const InputDecoration(hintText: 'What would you like to share?', alignLabelWithHint: true)),
      const SizedBox(height: 16),
      if (image != null) ClipRRect(borderRadius: BorderRadius.circular(16),
        child: Image.file(File(image!.path), height: 260, fit: BoxFit.cover)),
      OutlinedButton.icon(onPressed: busy ? null : chooseImage,
        icon: const Icon(Icons.photo_library_outlined), label: Text(image == null ? 'Choose a photo' : 'Change photo')),
      if (error != null) Padding(padding: const EdgeInsets.only(top: 12),
        child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
      const SizedBox(height: 16),
      FilledButton.icon(onPressed: busy ? null : publish,
        icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send_rounded),
        label: const Text('Publish')),
    ]),
  );
}
