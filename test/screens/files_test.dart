import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tfncompanion/screens/files_screen.dart';

import '../api/recorded.dart';
import 'harness.dart';

void main() {
  const root =
      '{"ok":true,"root":"data","free":22868,"path":"/","items":[{"n":"notes.txt","d":0,"s":1500,"t":1797890000},'
      '{"n":"midi","d":1,"s":0,"t":0},{"n":"Alarms","d":1,"s":0,"t":0}]}';

  Future<Harness> open(WidgetTester tester) async {
    final h = Harness(tester);
    h.board.routes['/files'] = (r) => switch (r.url.queryParameters) {
      {'op': 'put'} => json('{"ok":true,"msg":"3 bytes in 1 ms"}'),
      {'op': 'get'} => http.Response('hello', 200, headers: {'x-file-size': '5'}),
      {'root': 'card'} => json('{"ok":false,"msg":"no SD card in the board"}'),
      {'path': '/midi'} => json('{"ok":true,"root":"data","free":22868,"path":"/midi","items":[]}'),
      _ => json(root),
    };
    await h.show(const FilesScreen(boardId));
    return h;
  }

  testWidgets('lists folders first, opens one, and shares a file', (tester) async {
    final h = await open(tester);
    expect(tester.getTopLeft(find.text('Alarms')).dy, lessThan(tester.getTopLeft(find.text('midi')).dy));
    expect(tester.getTopLeft(find.text('midi')).dy, lessThan(tester.getTopLeft(find.text('notes.txt')).dy));
    expect(find.textContaining('1.5 KB'), findsOneWidget);
    expect(find.text('22.3 MB free'), findsOneWidget);

    await h.tap(find.text('notes.txt'));
    expect(h.shared, [('notes.txt', 'hello')]);
    expect(h.asked('/files').last.url.queryParameters, {'op': 'get', 'root': 'data', 'path': '/notes.txt'});

    await h.tap(find.text('midi'));
    expect(find.text('This folder is empty.'), findsOneWidget);
    expect(find.text('SD card'), findsNothing);
  });

  testWidgets('says that there is no card', (tester) async {
    final h = await open(tester);
    await h.tap(find.text('SD card'));
    expect(find.text('no SD card in the board'), findsOneWidget);
    await h.tap(find.text('Board'));
    expect(find.text('notes.txt'), findsOneWidget);
  });

  testWidgets('uploads into the open folder, and asks before it replaces', (tester) async {
    final h = await open(tester);
    h.picked = [
      outgoing('notes.txt', [1, 2, 3], changed: DateTime.fromMillisecondsSinceEpoch(1797890000000)),
      outgoing('a b+c.txt', [4]),
    ];
    await h.tap(find.byTooltip('Upload here'));
    await h.tap(find.text('Cancel'));
    expect(h.board.requests.where((r) => r.method == 'POST'), isEmpty);

    await h.tap(find.byTooltip('Upload here'));
    expect(find.text('Replace notes.txt?'), findsOneWidget);
    await h.tap(find.text('Replace'));
    final sent = h.board.requests.where((r) => r.method == 'POST').toList();
    expect(sent.first.url.queryParameters, {'op': 'put', 'root': 'data', 'path': '/notes.txt', 't': '1797890000'});
    expect(sent.first.bodyBytes, [1, 2, 3]);
    expect(sent.last.url.query, contains('path=%2Fa%20b%2Bc.txt'));
    expect(h.board.requests.last.url.queryParameters['op'], 'ls', reason: 'the list is read again');
  });

  testWidgets('a name in other letters is the same file', (tester) async {
    final h = await open(tester);
    h.picked = [
      outgoing('Notes.TXT', [1]),
    ];
    await h.tap(find.byTooltip('Upload here'));
    expect(find.text('Replace Notes.TXT?'), findsOneWidget);
  });

  testWidgets('a file that does not come whole is not shared', (tester) async {
    final h = await open(tester);
    h.board.routes['/files'] = (_) => http.Response('hel', 200, headers: {'x-file-size': '5'});
    await h.tap(find.text('notes.txt'));
    expect(h.shared, isEmpty);
    expect(find.textContaining('in the middle of the file'), findsOneWidget);
  });
}
