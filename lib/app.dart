import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';

class VideoGramApp extends StatelessWidget {
  const VideoGramApp({super.key});
  @override
  Widget build(BuildContext context) {
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_ANON_KEY');
    final configured = url.isNotEmpty && key.isNotEmpty;
    return MaterialApp(
      title: 'Videogram',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF090B10),
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFFF3158), brightness: Brightness.dark),
        appBarTheme: const AppBarTheme(backgroundColor: Color(0xFF090B10), foregroundColor: Colors.white),
        inputDecorationTheme: InputDecorationTheme(
          filled: true, fillColor: const Color(0xFF171B25),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
        ),
      ),
      home: !configured
          ? const _SetupNotice()
          : StreamBuilder<AuthState>(
              stream: Supabase.instance.client.auth.onAuthStateChange,
              builder: (context, snapshot) => Supabase.instance.client.auth.currentSession == null
                  ? const AuthScreen() : const HomeShell(),
            ),
    );
  }
}

class _SetupNotice extends StatelessWidget {
  const _SetupNotice();
  @override
  Widget build(BuildContext context) => const Scaffold(
    body: Center(child: Padding(
      padding: EdgeInsets.all(28),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.play_circle_fill_rounded, size: 64, color: Color(0xFFFF3158)),
        SizedBox(height: 16),
        Text('Videogram', style: TextStyle(fontSize: 30, fontWeight: FontWeight.bold)),
        SizedBox(height: 12),
        Text('Supabase build settings are not configured. Add SUPABASE_URL and SUPABASE_ANON_KEY to GitHub Actions secrets.',
          textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)),
      ]),
    )),
  );
}
