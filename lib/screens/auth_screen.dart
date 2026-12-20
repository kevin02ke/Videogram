import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});
  @override
  State<AuthScreen> createState() => _AuthScreenState();
}
class _AuthScreenState extends State<AuthScreen> {
  final email = TextEditingController();
  final password = TextEditingController();
  final username = TextEditingController();
  bool signUp = false;
  bool busy = false;
  String? error;
  String? notice;

  @override
  void dispose() {
    email.dispose();
    password.dispose();
    username.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    setState(() { busy = true; error = null; notice = null; });
    try {
      final auth = Supabase.instance.client.auth;
      if (signUp) {
        final cleanUsername = username.text.trim();
        if (!RegExp(r'^[A-Za-z0-9_.]{3,30}
        if (result.session == null && mounted) {
          setState(() => notice = 'Check your email to confirm your account.');
        }
      } else {
        await auth.signInWithPassword(
          email: email.text.trim(),
          password: password.text,
        );
      }
    } on AuthException catch (exception) {
      if (mounted) setState(() => error = exception.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Unable to continue. Please try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> resetPassword() async {
    final address = email.text.trim();
    if (address.isEmpty) {
      setState(() => error = 'Enter your email address first.');
      return;
    }
    setState(() { busy = true; error = null; notice = null; });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(address);
      if (mounted) setState(() => notice = 'Reset instructions sent if the account exists.');
    } on AuthException catch (exception) {
      if (mounted) setState(() => error = exception.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not send reset email. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(26),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: 76, height: 76, alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFFF3158).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFFF3158).withValues(alpha: 0.24)),
            ),
            child: const Icon(Icons.play_circle_fill_rounded, size: 48, color: Color(0xFFFF3158)),
          ),
          const SizedBox(height: 18),
          const Text('Videogram', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -0.8)),
          const SizedBox(height: 5),
          const Text('Z3x Team', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Colors.white54, letterSpacing: 2.0, fontWeight: FontWeight.w600)),
          const SizedBox(height: 14),
          Text(signUp ? 'Create account' : 'Sign in',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 24),
          if (signUp) ...[
            TextField(controller: username,
              textCapitalization: TextCapitalization.none,
              decoration: const InputDecoration(labelText: 'Username',
                prefixIcon: Icon(Icons.alternate_email))),
            const SizedBox(height: 14),
          ],
          TextField(controller: email, keyboardType: TextInputType.emailAddress,
            textCapitalization: TextCapitalization.none,
            decoration: const InputDecoration(labelText: 'Email address',
              prefixIcon: Icon(Icons.email_outlined))),
          const SizedBox(height: 14),
          TextField(controller: password, obscureText: true,
            decoration: const InputDecoration(labelText: 'Password',
              prefixIcon: Icon(Icons.lock_outline))),
          if (!signUp)
            Align(alignment: Alignment.centerRight,
              child: TextButton(onPressed: busy ? null : resetPassword,
                child: const Text('Forgot password?'))),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
          if (notice != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Text(notice!, style: const TextStyle(color: Colors.lightGreenAccent))),
          const SizedBox(height: 18),
          FilledButton(onPressed: busy ? null : submit,
            child: busy
              ? const SizedBox(height: 22, width: 22,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(signUp ? 'Create account' : 'Sign in')),
          const SizedBox(height: 8),
          TextButton(onPressed: busy ? null : () => setState(() {
            signUp = !signUp; error = null; notice = null;
          }), child: Text(signUp
            ? 'Already registered? Sign in'
            : 'Create an account')),
        ]),
      ),
    ))),
  );
}).hasMatch(cleanUsername)) {
          throw AuthException('Username must be 3–30 characters using letters, numbers, dots or underscores.');
        }
        final available = await auth.rpc('is_username_available',
          params: {'candidate_username': cleanUsername});
        if (available != true) {
          throw AuthException('That username is already taken. Choose another one.');
        }
        final result = await auth.signUp(
          email: email.text.trim(),
          password: password.text,
          data: {'username': cleanUsername},
        );
        if (result.session == null && mounted) {
          setState(() => notice = 'Check your email to confirm your account.');
        }
      } else {
        await auth.signInWithPassword(
          email: email.text.trim(),
          password: password.text,
        );
      }
    } on AuthException catch (exception) {
      if (mounted) setState(() => error = exception.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Unable to continue. Please try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> resetPassword() async {
    final address = email.text.trim();
    if (address.isEmpty) {
      setState(() => error = 'Enter your email address first.');
      return;
    }
    setState(() { busy = true; error = null; notice = null; });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(address);
      if (mounted) setState(() => notice = 'Reset instructions sent if the account exists.');
    } on AuthException catch (exception) {
      if (mounted) setState(() => error = exception.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not send reset email. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(26),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            width: 76, height: 76, alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFFF3158).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: const Color(0xFFFF3158).withValues(alpha: 0.24)),
            ),
            child: const Icon(Icons.play_circle_fill_rounded, size: 48, color: Color(0xFFFF3158)),
          ),
          const SizedBox(height: 18),
          const Text('Videogram', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800, letterSpacing: -0.8)),
          const SizedBox(height: 5),
          const Text('Z3x Team', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Colors.white54, letterSpacing: 2.0, fontWeight: FontWeight.w600)),
          const SizedBox(height: 14),
          Text(signUp ? 'Create account' : 'Sign in',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 24),
          if (signUp) ...[
            TextField(controller: username,
              textCapitalization: TextCapitalization.none,
              decoration: const InputDecoration(labelText: 'Username',
                prefixIcon: Icon(Icons.alternate_email))),
            const SizedBox(height: 14),
          ],
          TextField(controller: email, keyboardType: TextInputType.emailAddress,
            textCapitalization: TextCapitalization.none,
            decoration: const InputDecoration(labelText: 'Email address',
              prefixIcon: Icon(Icons.email_outlined))),
          const SizedBox(height: 14),
          TextField(controller: password, obscureText: true,
            decoration: const InputDecoration(labelText: 'Password',
              prefixIcon: Icon(Icons.lock_outline))),
          if (!signUp)
            Align(alignment: Alignment.centerRight,
              child: TextButton(onPressed: busy ? null : resetPassword,
                child: const Text('Forgot password?'))),
          if (error != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
          if (notice != null) Padding(padding: const EdgeInsets.only(top: 12),
            child: Text(notice!, style: const TextStyle(color: Colors.lightGreenAccent))),
          const SizedBox(height: 18),
          FilledButton(onPressed: busy ? null : submit,
            child: busy
              ? const SizedBox(height: 22, width: 22,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : Text(signUp ? 'Create account' : 'Sign in')),
          const SizedBox(height: 8),
          TextButton(onPressed: busy ? null : () => setState(() {
            signUp = !signUp; error = null; notice = null;
          }), child: Text(signUp
            ? 'Already registered? Sign in'
            : 'Create an account')),
        ]),
      ),
    ))),
  );
}