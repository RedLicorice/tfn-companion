import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tfncompanion/screens/motion.dart';

void main() {
  Widget app(Widget child, {bool still = false}) => MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: still),
        child: Scaffold(body: child),
      ),
    ),
  );

  testWidgets('a device that takes long to wake says so', (tester) async {
    await tester.pumpWidget(app(const Waking(name: 'BEBC')));
    expect(find.text('Reaching BEBC'), findsOneWidget);
    await tester.pump(Waking.patience);
    await tester.pump(gentle);
    await tester.pump(gentle);
    expect(find.text('Reaching BEBC'), findsNothing);
    expect(find.textContaining('Waking it up'), findsOneWidget);
  });

  testWidgets('nothing moves with Reduce Motion', (tester) async {
    await tester.pumpWidget(
      app(
        still: true,
        const Column(
          children: [
            Appear(index: 3, child: Text('row')),
            Waking(name: 'BEBC'),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
    expect(
      tester
          .widget<FadeTransition>(find.ancestor(of: find.text('row'), matching: find.byType(FadeTransition)).first)
          .opacity
          .value,
      1,
    );
  });
}
