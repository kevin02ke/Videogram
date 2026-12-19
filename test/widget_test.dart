import 'package:flutter_test/flutter_test.dart';
import 'package:videogram/app.dart';

void main() {
  testWidgets('shows branded setup notice when Supabase build secrets are absent', (tester) async {
    await tester.pumpWidget(const VideoGramApp());
    expect(find.text('Videogram'), findsOneWidget);
    expect(find.text('Developed & maintained by Z3x Team'), findsOneWidget);
    expect(find.text('App configuration required.'), findsOneWidget);
  });
}
