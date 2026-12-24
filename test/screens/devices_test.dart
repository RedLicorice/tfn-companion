import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tfn_link/tfn_link.dart';
import 'package:tfncompanion/devices/device.dart';
import 'package:tfncompanion/devices/devices.dart';
import 'package:tfncompanion/devices/store.dart';
import 'package:tfncompanion/screens/devices_screen.dart';

import '../api/recorded.dart';
import '../devices/fake_boards.dart';
import '../fake_link.dart';

void main() {
  late FakeNetwork network;
  late FakeLinkHostApi link;
  late MemoryStore store;
  late StreamController<LinkStatus> events;

  setUp(() {
    network = FakeNetwork();
    link = FakeLinkHostApi();
    store = MemoryStore();
    events = StreamController<LinkStatus>.broadcast();
  });
  tearDown(() => events.close());

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          ...fakeLink(link, events),
          deviceStoreProvider.overrideWithValue(store),
          httpClientProvider.overrideWithValue(network.client),
          networkEventsProvider.overrideWithValue(const Stream.empty()),
        ],
        child: const MaterialApp(home: DevicesScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  FakeBoard onWifi({String? password}) {
    store.devices = [const Device(id: boardId, name: 'TFN TEST', wifi: '192.0.2.10')];
    return network.boards['192.0.2.10'] = FakeBoard(password: password);
  }

  testWidgets('says how to get a first device', (tester) async {
    await pumpApp(tester);
    expect(find.textContaining('SETUP > IPHONE'), findsOneWidget);
  });

  testWidgets('adds a device by address, and says why it cannot', (tester) async {
    network.boards['192.0.2.10'] = FakeBoard();
    await pumpApp(tester);
    await tester.tap(find.text('Add device'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '192.0.2.77');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('The device does not answer.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '192.0.2.10');
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('TFN TEST'), findsOneWidget);
  });

  testWidgets('a device shows its state, its functions and its neighbours', (tester) async {
    onWifi();
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Battery 73%'), findsOneWidget);
    expect(find.textContaining('over the network'), findsOneWidget);
    for (final s in [
      'Files',
      'Songs',
      'MIDI songs',
      'Walkie & friends',
      'Apps',
      'Companions',
      'Gamepad',
      'Add KITCHEN',
    ]) {
      await tester.scrollUntilVisible(find.text(s), 100, scrollable: find.byType(Scrollable).first);
    }
  });

  testWidgets('controls reach the board; power off asks first', (tester) async {
    final board = onWifi();
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Screen on'));
    await tester.pumpAndSettle();
    expect(board.requests.last.url.query, 'screen=1');
    await tester.tap(find.text('Power off'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(board.requests.where((r) => r.url.query.contains('poweroff')), isEmpty);
    await tester.drag(find.byType(Slider).last, const Offset(-60, 0));
    await tester.pumpAndSettle();
    expect(board.requests.where((r) => r.url.queryParameters.containsKey('vol')), hasLength(1));
  });

  testWidgets('asks for the password, then opens', (tester) async {
    onWifi(password: 'secret');
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter password'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'secret');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(store.passwords[boardId], 'secret');
    expect(find.textContaining('Battery 73%'), findsOneWidget);
  });

  testWidgets('an unreachable device says so and can be tried again', (tester) async {
    onWifi();
    final board = network.boards.remove('192.0.2.10')!;
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    expect(find.textContaining('does not answer'), findsOneWidget);
    network.boards['192.0.2.10'] = board;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Battery 73%'), findsOneWidget);
  });

  testWidgets('a device that stops answering does not look connected', (tester) async {
    onWifi();
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Battery 73%'), findsOneWidget);
    network.boards.clear();
    await tester.fling(find.textContaining('Battery 73%'), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(find.textContaining('Battery 73%'), findsNothing);
    expect(find.textContaining('does not answer'), findsOneWidget);
  });

  testWidgets('says when the functions did not load', (tester) async {
    final board = onWifi()..noPages = true;
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    final retry = find.textContaining('functions did not load');
    await tester.scrollUntilVisible(retry, 100, scrollable: find.byType(Scrollable).first);
    board.noPages = false;
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.text('Files'), findsOneWidget);
  });

  testWidgets('a new open app on the board refreshes its screen', (tester) async {
    onWifi();
    store.devices = [store.devices.single.copyWith(bleId: bleId)];
    link.current = linkStatus(pebbles: [pebble(appId: 'MENU')]);
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    final board = network.boards['192.0.2.10']!;
    final before = board.paths.where((p) => p == '/api/ctl').length;
    events.add(linkStatus(pebbles: [pebble(appId: 'CLOCK')]));
    await tester.pumpAndSettle();
    expect(board.paths.where((p) => p == '/api/ctl').length, before + 1);
  });

  testWidgets('sets a notification filter', (tester) async {
    final board = onWifi();
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('iPhone notifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List only'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Off').last);
    await tester.pumpAndSettle();
    expect(board.requests.last.url.queryParameters, {'set': '1', 'id': 'com.example.chat', 'f': 'off'});
  });

  testWidgets('removes an app of the notifications with a swipe', (tester) async {
    final board = onWifi();
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('iPhone notifications'));
    await tester.pumpAndSettle();

    // An app with the normal setting goes at once.
    await tester.drag(find.text('Messages'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(board.requests.last.url.queryParameters, {'set': '1', 'id': 'com.apple.MobileSMS', 'f': 'remove'});
    expect(find.text('Messages'), findsNothing);

    // One that is kept quiet would alert again: that is asked first.
    final before = board.requests.length;
    await tester.drag(find.text('Chat'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(board.requests, hasLength(before));
    expect(find.text('Chat'), findsOneWidget);
    await tester.drag(find.text('Chat'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsNothing);
    expect(find.textContaining('after their first notification'), findsOneWidget);
  });

  testWidgets('an app that the device did not remove stays in the list', (tester) async {
    onWifi().oldFilter = true;
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('iPhone notifications'));
    await tester.pumpAndSettle();
    await tester.drag(find.text('Messages'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Messages'), findsOneWidget);
    expect(find.textContaining('Update'), findsOneWidget);
  });

  testWidgets('removes a device after a question', (tester) async {
    onWifi();
    await pumpApp(tester);
    await tester.tap(find.text('TFN TEST'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Show menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(store.devices, isEmpty);
    expect(find.textContaining('No devices yet'), findsOneWidget);
  });
}
