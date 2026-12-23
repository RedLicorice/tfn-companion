import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tfn_link/tfn_link.dart';
import 'package:tfncompanion/devices/devices.dart';
import 'package:tfncompanion/devices/store.dart';
import 'package:tfncompanion/main.dart';

import 'devices/fake_boards.dart';
import 'fake_link.dart';

void main() {
  testWidgets('app shows its title', (tester) async {
    final events = StreamController<LinkStatus>.broadcast();
    addTearDown(events.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...fakeLink(FakeLinkHostApi(), events),
          deviceStoreProvider.overrideWithValue(MemoryStore()),
          networkEventsProvider.overrideWithValue(const Stream.empty()),
        ],
        child: const TfnCompanionApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('TFN Companion'), findsOneWidget);
    final ctx = tester.element(find.text('TFN Companion'));
    expect(Theme.of(ctx).brightness, Brightness.dark);
  });
}
