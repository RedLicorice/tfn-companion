import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:tfncompanion/api/pad_api.dart';
import 'package:tfncompanion/screens/gamepad_screen.dart';

import '../api/recorded.dart';
import 'harness.dart';

void main() {
  Future<Harness> open(WidgetTester tester, {String answer = pad}) async {
    final h = Harness(tester);
    h.board.routes['/api/pad'] = (r) => json(r.method == 'POST' ? 'saved' : answer);
    await h.show(const GamepadScreen(boardId));
    return h;
  }

  testWidgets('shows the active profile with the settings of its mode', (tester) async {
    final h = await open(tester);
    expect(find.text('Tilt is a stick, gestures are buttons'), findsOneWidget);
    expect(find.text('Fire button'), findsNothing);
    await h.tap(find.widgetWithText(ChoiceChip, 'RETRO'));
    await h.scrollTo(find.text('Fire button'));
    expect(find.text('Left half, tap or whole screen'), findsNothing);
  });

  testWidgets('saves every value, the changed ones and the others', (tester) async {
    final h = await open(tester);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Save')).onPressed, isNull);
    await tester.enterText(find.byType(TextFormField).first, 'MY PADè');
    await h.tap(find.widgetWithText(ChoiceChip, 'RETRO'));
    await h.tap(find.text('The device uses this profile'));
    await h.tap(find.text('Save'));
    final sent = h.asked('/api/pad').last;
    expect(sent.method, 'POST');
    expect(sent.bodyFields, {...PadConfig.fromJson(_decoded).toForm(), 'name': 'MY PAD', 'active': '0'});
    expect(find.textContaining('Saved.'), findsOneWidget);
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Save')).onPressed, isNull);
  });

  testWidgets('a save that fails keeps the changes', (tester) async {
    final h = await open(tester);
    await tester.enterText(find.byType(TextFormField).first, 'MY PAD');
    await tester.pump();
    h.board.routes['/api/pad'] = (r) => r.method == 'POST' ? throw http.ClientException('gone') : json(pad);
    await h.tap(find.text('Save'));
    expect(find.text('The device does not answer.'), findsOneWidget);
    h.board.routes['/api/pad'] = (r) => json(r.method == 'POST' ? 'saved' : pad);
    expect(find.text('MY PAD'), findsOneWidget);
    await h.tap(find.text('Save'));
    expect(h.asked('/api/pad').last.bodyFields['name'], 'MY PAD');
  });

  testWidgets('does not send what the device would refuse', (tester) async {
    final h = await open(tester);
    await tester.enterText(find.byType(TextFormField).at(1), '');
    await tester.pump();
    await h.tap(find.text('Save'));
    expect(find.text('A profile needs a name.'), findsOneWidget);
    expect(h.asked('/api/pad').where((r) => r.method == 'POST'), isEmpty);
    final c = PadConfig.fromJson(_decoded)..profiles.first.values.addAll({'dead': 30, 'range': 31});
    expect(c.problem, contains('dead zone'));
  });

  testWidgets('a device that has not read its settings can open GAMEPAD', (tester) async {
    final empty = pad.replaceAll(RegExp('"name":"[^"]*"'), '"name":""');
    final h = await open(tester, answer: empty);
    expect(find.byType(TextFormField), findsNothing);
    h.board.routes['/api/pad'] = (_) => json(pad);
    await h.tap(find.text('Open GAMEPAD on the device'));
    expect(h.asked('/api/ctl').single.url.query, 'open=GAMEPAD');
    expect(find.widgetWithText(ChoiceChip, 'RETRO'), findsOneWidget);
  });
}

final _decoded = jsonDecode(pad) as Map<String, dynamic>;
