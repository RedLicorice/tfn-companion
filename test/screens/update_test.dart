import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:tfncompanion/api/update_api.dart';
import 'package:tfncompanion/screens/update_screen.dart';

import '../api/recorded.dart';
import 'fake_socket.dart';
import 'harness.dart';

String body(String state, {String url = 'http://192.0.2.1:8791', Map<String, Object> more = const {}}) => jsonEncode({
  'can': true,
  'state': state,
  'auto': true,
  'night': false,
  'checked': 0,
  'ver': 'DEV-261224124407-895e3e16',
  'new': 'DEV-261225080000-00112233',
  'back': '',
  'msg': state == 'failed' ? 'THE UPDATE SERVER DOES NOT ANSWER' : '',
  'url': url,
  ...more,
});

void main() {
  late List<FakeSocket> sockets;
  late String now;

  Future<Harness> open(
    WidgetTester tester,
    String state, {
    String url = FirmwareUpdate.publicServer,
    bool broken = false,
  }) async {
    final h = Harness(tester);
    sockets = [];
    now = body(state, url: url);
    h.board.routes['/api/update'] = (r) => json(now);
    await h.show(
      const UpdateScreen(boardId),
      overrides: [updateSocketProvider.overrideWithValue((uri, _) => (sockets..add(FakeSocket(broken: broken))).last)],
    );
    return h;
  }

  List<String> posted(Harness h) => [
    for (final http.Request r in h.asked('/api/update'))
      if (r.method == 'POST') r.url.query,
  ];

  testWidgets('checks, follows the device to the new firmware, and installs it', (tester) async {
    final h = await open(tester, 'latest');
    expect(find.text('Up to date'), findsOneWidget);
    expect(find.text('Use the public server'), findsNothing);
    now = body('checking', url: FirmwareUpdate.publicServer);
    await h.tap(find.text('Check now'));
    expect(posted(h), ['check=1']);
    expect(find.text('Looking for a new firmware'), findsOneWidget);

    sockets.single.incoming.add(body('ready', more: {'notes': 'Faster store'}));
    await h.settle();
    expect(find.textContaining('New firmware: '), findsOneWidget);
    expect(find.text('Faster store'), findsOneWidget);
    await h.tap(find.text('Install'));
    await h.tap(find.widgetWithText(FilledButton, 'Install').last);
    expect(posted(h).last, 'install=1');

    sockets.single.incoming.add(body('loading', more: {'done': 1500000, 'size': 3000000}));
    await h.settle();
    expect(find.text('Installing: 50%'), findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator)).value, 0.5);
  });

  testWidgets('a device that goes in the middle of an install restarts, and is asked again once', (tester) async {
    final h = await open(tester, 'loading');
    now = body('latest', more: {'ver': 'DEV-261225080000-00112233'});
    await sockets.single.incoming.close();
    await h.settle();
    expect(find.text('Restarting with the new firmware'), findsOneWidget);
    await tester.pump(UpdateNotifier.restartTime);
    await h.settle();
    expect(find.text('Up to date'), findsOneWidget);
    expect(sockets, hasLength(2));
  });

  testWidgets('a device that installs answers nobody: coming back to the app does not lose it', (tester) async {
    final h = await open(tester, 'ready');
    sockets.single.incoming.add(body('loading', more: {'done': 1500000, 'size': 3000000}));
    await h.settle();
    h.board.asleep = true;
    h.network.add(null);
    await tester.pump(const Duration(seconds: 5));
    await h.settle();
    expect(find.text('Installing: 50%'), findsOneWidget);

    // The install failed: the way is checked again as always.
    h.board.asleep = false;
    sockets.single.incoming.add(body('failed'));
    await h.settle();
    h.board.asleep = true;
    h.network.add(null);
    await tester.pump(const Duration(seconds: 5));
    await h.settle();
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('a firmware without the socket: the app says that it goes quiet', (tester) async {
    final h = await open(tester, 'ready', broken: true);
    now = body('loading');
    await h.tap(find.text('Install'));
    await h.tap(find.widgetWithText(FilledButton, 'Install').last);
    expect(find.textContaining('does not answer until it has restarted'), findsOneWidget);
  });

  testWidgets('a home server can become the public one, with an address the firmware can read', (tester) async {
    final h = await open(tester, 'failed', url: 'http://192.0.2.1:8791');
    expect(find.text('The update server does not answer.'), findsOneWidget);
    now = body('idle', url: FirmwareUpdate.publicServer);
    await h.tap(find.text('Use the public server'));
    expect(posted(h), ['url=${FirmwareUpdate.publicServer}']);
    expect(find.text('The public server of G-OS'), findsOneWidget);
  });

  test('the name of a build has its time in UTC', () {
    expect(FirmwareUpdate.builtAt('DEV-261224124407-895e3e16'), DateTime.utc(2026, 12, 24, 12, 44, 7).toLocal());
    expect(FirmwareUpdate.builtAt('1.2.0'), isNull);
  });
}
