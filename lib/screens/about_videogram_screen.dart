import 'package:flutter/material.dart';

class AboutVideogramScreen extends StatelessWidget {
  const AboutVideogramScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('About Videogram')),
    body: ListView(padding: const EdgeInsets.all(22), children: [
      const SizedBox(height: 18),
      Center(child: Container(width: 104, height: 104,
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(30),
          gradient: const LinearGradient(colors: [Color(0xFFFF3158), Color(0xFFB500EF)]),
          boxShadow: [BoxShadow(color: const Color(0xFFFF3158).withValues(alpha: .22), blurRadius: 26, spreadRadius: 2)]),
        child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 70))),
      const SizedBox(height: 20),
      const Center(child: Text('Videogram', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, letterSpacing: -.8))),
      const SizedBox(height: 8),
      const Center(child: Text('Share moments. Discover creators. Connect.',
        textAlign: TextAlign.center, style: TextStyle(color: Colors.white60))),
      const SizedBox(height: 28),
      Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [Icon(Icons.info_outline_rounded, color: Color(0xFFFF7890)), SizedBox(width: 10),
            Text('Platform identity', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))]),
          const SizedBox(height: 10),
          const Text('Videogram is its own platform brand. Z3x Team is credited for development and maintenance and is not presented as the app owner.',
            style: TextStyle(color: Colors.white70, height: 1.5)),
        ]))),
      const SizedBox(height: 14),
      Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [Icon(Icons.handyman_outlined, color: Color(0xFFFF7890)), SizedBox(width: 10),
            Text('Development & maintenance', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))]),
          const SizedBox(height: 10),
          const Text('Z3x Team', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text('Builds, supports, and maintains Videogram.', style: TextStyle(color: Colors.white70)),
        ]))),
    ]),
  );
}
