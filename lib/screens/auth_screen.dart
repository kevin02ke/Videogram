import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}
class _AuthScreenState extends State<AuthScreen> {
  final email = TextEditingController(), password = TextEditingController(), username = TextEditingController();
  bool signUp = false, busy = false;
  String? error, notice;
  @override
  void dispose() { email.dispose(); password.dispose(); username.dispose(); super.dispose(); }

  Future<void> submit() async {
    setState(() { busy = true; error = null; notice = null; });
    try {
      final auth = Supabase.instance.client.auth;
      if (signUp) {
        if (username.text.trim().length < 3) throw const AuthException('Username must be at least 3 characters.');
        final result = await auth.signUp(email: email.text.trim(), password: password.text,
          data: {'username': username.text.trim()});
        if (result.session == null && mounted) setState(() => notice = 'Check your email to confirm your account.');
      } else {
        await auth.signInWithPassword(email: email.text.trim(), password: password.text);
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Unable to continue. Please try again.');
    } finally { if (mounted) setState(() => busy = false); }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(26),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.play_circle_fill_rounded, size: 68, color: Color(0xFFFF3158)),
          const SizedBox(height: 12),
          const Text('videogram', textAlign: TextAlign.center, style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text(signUp ? 'Create your account and join the community.' : 'Your people. Your videos. Your moments.',
            textAlign: TextAlign.center, style: const TextStyle(color: Colors.white60)),
          const SizedBox(height: 32),
          if (signUp) ...[TextField(controller: username, decoration: const InputDecoration(labelText: 'Username', prefixIcon: Icon(Icons.alternate_email))), const SizedBox(height: 14)],
          TextField(controller: email, keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email address', prefixIcon: Icon(Icons.email_outlined))),
          const SizedBox(height: 14),
          TextField(controller: password, obscureText: true,
            decoration: const InputDecoration(labelText: 'Password', prefixIcon: Icon(Icons.lock_outline))),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
          if (notice != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(notice!, style: const TextStyle(color: Colors.lightGreenAccent))),
          const SizedBox(height: 22),
          FilledButton(onPressed: busy ? null : submit,
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFF3158), minimumSize: const Size.fromHeight(54)),
            child: busy ? const SizedBox(height: 22, width: 22, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(signUp ? 'Create account' : 'Sign in')),
          TextButton(onPressed: busy ? null : () => setState(() { signUp = !signUp; error = null; notice = null; }),
            child: Text(signUp ? 'Already registered? Sign in' : 'New to Videogram? Create account')),
        ]),
      ),
    ))),
  );
}
