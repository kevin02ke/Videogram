import 'package:flutter_test/flutter_test.dart';
import 'package:videogram/app.dart';

void main() {
  testWidgets('shows setup notice when Supabase build secrets are absent', (tester) async {
    await tester.pumpWidget(const VideoGramApp());
    expect(find.text('Videogram'), findsOneWidget);
    expect(find.textContaining('Supabase build settings are not configured'), findsOneWidget);
  });
}
