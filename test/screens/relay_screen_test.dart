import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tfn_link/tfn_link.dart';
import 'package:tfncompanion/screens/relay_screen.dart';

import '../fake_link.dart';

void main() {
  late StreamController<LinkStatus> events;

  setUp(() => events = StreamController<LinkStatus>.broadcast());
  tearDown(() => events.close());

  Future<void> pumpScreen(WidgetTester tester, FakeLinkHostApi api) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: fakeLink(api, events),
        child: const MaterialApp(home: RelayScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows the traffic of each board', (tester) async {
    final api = FakeLinkHostApi(
      initial: linkStatus(
        pebbles: [
          pebble(bytesIn: 2048, bytesOut: 1024),
          pebble(id: 'b', name: 'KITCHEN', bytesIn: 512),
        ],
      ),
    );
    await pumpScreen(tester, api);
    await tester.scrollUntilVisible(find.text('KITCHEN'), 100, scrollable: find.byType(Scrollable).first);
    expect(find.text('In 2 KB, out 1 KB'), findsOneWidget);
    expect(find.text('In 512 B, out 0 B'), findsOneWidget);
  });

  testWidgets('toggling LAN saves settings', (tester) async {
    final api = FakeLinkHostApi(initial: linkStatus(pebbles: [pebble()]));
    await pumpScreen(tester, api);
    await tester.tap(find.widgetWithText(SwitchListTile, 'LAN'));
    await tester.pumpAndSettle();
    expect(api.saved, hasLength(1));
    final s = api.saved.single;
    expect(s.lan, isFalse);
    expect([s.relayEnabled, s.internet, s.vpn], [true, true, true]);
    expect(s.stayLive, isFalse);
    expect(s.vpnPrefixes, '');
  });

  testWidgets('bad prefixes show error and keep field', (tester) async {
    final api = FakeLinkHostApi()..failWith = 'vpn_prefixes';
    await pumpScreen(tester, api);
    final field = find.byKey(const Key('vpnPrefixes'));
    await tester.scrollUntilVisible(field, 100, scrollable: find.byType(Scrollable).first);
    await tester.enterText(field, '10.8.0.0/24,x');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.textContaining('not an IPv4 prefix'), findsOneWidget);
    expect(find.text('10.8.0.0/24,x'), findsOneWidget);
    expect(api.stored.vpnPrefixes, '');
  });
}
