import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:tfn_link/tfn_link.dart';
import 'package:tfncompanion/api/files_api.dart';
import 'package:tfncompanion/devices/device.dart';
import 'package:tfncompanion/devices/devices.dart';
import 'package:tfncompanion/devices/store.dart';
import 'package:tfncompanion/screens/transfer.dart';

import '../api/recorded.dart';
import '../devices/fake_boards.dart';
import '../fake_link.dart';

http.Response json(String s) => http.Response.bytes(utf8.encode(s), 200);
http.Response done(http.Request r) => http.Response('', 303, headers: {'location': '/'});

Outgoing outgoing(String name, List<int> bytes, {DateTime? changed}) =>
    (name: name, size: bytes.length, read: () => Stream.value(Uint8List.fromList(bytes)), changed: changed);

/// One screen of a device on the network, with a fake iPhone around it.
class Harness {
  Harness(this.tester);

  final WidgetTester tester;
  final board = FakeBoard();
  final link = FakeLinkHostApi();
  final events = StreamController<LinkStatus>.broadcast();

  /// Another network, or the app is back on the screen.
  final network = StreamController<void>.broadcast();

  /// What the user picks next, and the type that was asked for.
  List<Outgoing> picked = [];
  String? askedType;

  /// The files that reached the share sheet: name and content.
  final List<(String, String)> shared = [];

  Future<void> show(Widget screen, {List<Override> overrides = const []}) async {
    final scratch = Directory.systemTemp.createTempSync('g-os-test');
    addTearDown(() => scratch.deleteSync(recursive: true));
    addTearDown(events.close);
    addTearDown(network.close);
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          ...fakeLink(link, events),
          deviceStoreProvider.overrideWithValue(
            MemoryStore([const Device(id: boardId, name: 'TFN TEST', wifi: '192.0.2.10')]),
          ),
          httpClientProvider.overrideWithValue((FakeNetwork()..boards['192.0.2.10'] = board).client),
          networkEventsProvider.overrideWithValue(network.stream),
          scratchProvider.overrideWithValue(() => scratch.createTemp()),
          shareProvider.overrideWithValue((f) async => shared.add((f.uri.pathSegments.last, f.readAsStringSync()))),
          pickFilesProvider.overrideWithValue(({type}) async {
            askedType = type;
            return picked;
          }),
          ...overrides,
        ],
        child: MaterialApp(
          home: Navigator(onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => screen)),
        ),
      ),
    );
    await settle();
  }

  /// Lets real files and the frames after them come through.
  Future<void> settle() async {
    for (var i = 0; i < 25; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> tap(Finder what) async {
    await tester.tap(what);
    await settle();
  }

  Future<void> scrollTo(Finder what) => tester.scrollUntilVisible(what, 200, scrollable: find.byType(Scrollable).first);

  Iterable<http.Request> asked(String path) => board.requests.where((r) => r.url.path == path);
}
