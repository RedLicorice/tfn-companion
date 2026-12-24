import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:tfncompanion/screens/companions_screen.dart';

import '../api/companion_files.dart';
import '../api/recorded.dart';
import 'harness.dart';

void main() {
  Future<Harness> open(
    WidgetTester tester, {
    bool empty = false,
    String answer = '{"ok":true,"msg":"restored"}',
  }) async {
    final h = Harness(tester);
    h.board.routes['/api/comp'] = (r) => r.method == 'POST'
        ? json(answer)
        : empty
        ? http.Response('{"ok":false,"msg":"no file"}', 404)
        : http.Response.bytes(r.url.queryParameters['f'] == 'remotes' ? remotesFile() : companionsFile(), 200);
    await h.show(const CompanionsScreen(boardId));
    return h;
  }

  testWidgets('a device that has none says so', (tester) async {
    await open(tester, empty: true);
    expect(find.textContaining('None is paired'), findsOneWidget);
    expect(find.textContaining('None yet'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save a backup')).onPressed, isNull);
  });

  testWidgets('shows them, and the backup restores the same bytes', (tester) async {
    final h = await open(tester);
    expect(find.text('LAMP'), findsOneWidget);
    await h.tap(find.text('TV'));
    expect(find.text('POWER'), findsOneWidget);
    await h.scrollTo(find.text('Save a backup'));
    await h.tap(find.text('Save a backup'));
    final (name, text) = h.shared.single;
    expect(name, matches(r'^companions-\d{4}-\d\d-\d\d\.json$'));

    h.picked = [outgoing(name, utf8.encode(text))];
    await h.tap(find.text('Restore'));
    expect(find.textContaining('Restore 1 remote and 1 companion?'), findsOneWidget);
    await h.tap(find.widgetWithText(FilledButton, 'Restore'));
    final sent = h.asked('/api/comp').where((r) => r.method == 'POST').toList();
    expect(sent.map((r) => r.url.queryParameters['f']), ['remotes', 'companions']);
    expect(sent.map((r) => r.bodyBytes), [remotesFile(), companionsFile()]);
    expect(find.text('Restored.'), findsOneWidget);
  });

  testWidgets('says why the device refuses a backup', (tester) async {
    final h = await open(tester, answer: '{"ok":false,"msg":"close COMPANIONS and CONTROL on the board first"}');
    h.picked = [
      outgoing('b.json', utf8.encode('{"tfn_companion_backup":1,"companions":"${base64Encode(companionsFile())}"}')),
    ];
    await h.scrollTo(find.text('Restore'));
    await h.tap(find.text('Restore'));
    await h.tap(find.widgetWithText(FilledButton, 'Restore'));
    expect(find.textContaining('close COMPANIONS'), findsOneWidget);
    h.picked = [
      outgoing('b.json', [1, 2]),
    ];
    await h.tap(find.text('Restore'));
    expect(find.text('This is not a backup file.'), findsOneWidget);
  });
}
