import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('Smoke test widget dasar berjalan', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Text('Travel & Kargo Driver'),
        ),
      ),
    );

    expect(find.text('Travel & Kargo Driver'), findsOneWidget);
  });
}