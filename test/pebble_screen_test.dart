import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tfn_link/tfn_link.dart';
import 'package:tfncompanion/link/pebble_screen.dart';

import 'fake_link.dart';

void main() {
  late StreamController<LinkStatus> events;

  setUp(() => events = StreamController<LinkStatus>.broadcast());
  tearDown(() => events.close());

  Future<void> pumpScreen(WidgetTester tester, FakeLinkHostApi api) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: fakeLink(api, events),
        child: const MaterialApp(home: PebbleScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows pairing hint when no pebble', (tester) async {
    await pumpScreen(tester, FakeLinkHostApi());
    expect(find.textContaining('SETUP > IPHONE'), findsOneWidget);
  });

  testWidgets('shows relaying with traffic', (tester) async {
    final api = FakeLinkHostApi(
      initial: linkStatus(pebble: PebbleState.relaying, bytesIn: 2048, bytesOut: 1024, appId: 'WEATHER'),
    );
    await pumpScreen(tester, api);
    expect(find.text('Relaying'), findsOneWidget);
    expect(find.text('2 KB'), findsOneWidget);
    expect(find.text('1 KB'), findsOneWidget);
    expect(find.textContaining('WEATHER'), findsOneWidget);
  });

  testWidgets('status events update the screen', (tester) async {
    await pumpScreen(tester, FakeLinkHostApi());
    events.add(linkStatus(pebble: PebbleState.relaying));
    await tester.pumpAndSettle();
    expect(find.text('Relaying'), findsOneWidget);
  });

  testWidgets('an event during the first status call is not lost', (tester) async {
    final api = FakeLinkHostApi()..statusGate = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: fakeLink(api, events),
        child: const MaterialApp(home: PebbleScreen()),
      ),
    );
    await tester.pump();
    events.add(linkStatus(pebble: PebbleState.relaying));
    await tester.pump();
    api.statusGate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Relaying'), findsOneWidget);
  });

  testWidgets('toggling LAN saves settings', (tester) async {
    final api = FakeLinkHostApi(initial: linkStatus(pebble: PebbleState.relaying));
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
