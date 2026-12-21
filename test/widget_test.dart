import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tfncompanion/main.dart';

void main() {
  testWidgets('app shows its title', (tester) async {
    await tester.pumpWidget(const TfnCompanionApp());
    expect(find.text('TFN Companion'), findsOneWidget);
    final ctx = tester.element(find.text('TFN Companion'));
    expect(Theme.of(ctx).brightness, Brightness.dark);
  });
}
