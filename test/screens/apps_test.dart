import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:tfncompanion/api/apps_api.dart';
import 'package:tfncompanion/api/pebble_api.dart';
import 'package:tfncompanion/screens/account_screen.dart';
import 'package:tfncompanion/screens/apps_screen.dart';

import '../api/recorded.dart';
import 'harness.dart';

void main() {
  final opened = <Uri>[];

  Future<Harness> open(WidgetTester tester) async {
    final h = Harness(tester);
    opened.clear();
    h.board.routes['/api/apps'] = (r) => json(r.method == 'POST' ? '{"ok":true,"msg":"done"}' : apps);
    h.board.routes['/app/weather'] = (r) => r.method == 'POST' ? done(r) : json(accountPage);
    await h.show(
      const AppsScreen(boardId),
      overrides: [openPageProvider.overrideWithValue((uri) async => opened.add(uri))],
    );
    return h;
  }

  Future<void> choose(Harness h, String app, String what) async {
    await h.tap(find.descendant(of: find.widgetWithText(ListTile, app), matching: find.byIcon(Icons.more_vert)));
    await h.tap(find.text(what));
  }

  Iterable<Map<String, String>> posts(Harness h) =>
      h.asked('/api/apps').where((r) => r.method == 'POST').map((r) => r.url.queryParameters);

  testWidgets('lists the apps with what stops them, and the space', (tester) async {
    await open(tester);
    expect(find.textContaining('No valid signature', findRichText: true), findsOneWidget);
    expect(find.textContaining('SD card', findRichText: true), findsWidgets);
    expect(find.text('22.3 MB free of 24.6 MB'), findsOneWidget);
  });

  testWidgets('opens, moves and removes', (tester) async {
    final h = await open(tester);
    await h.tap(find.text('WEATHER'));
    expect(h.asked('/api/ctl').single.url.query, 'open=WEATHER');
    await choose(h, 'WEATHER', 'Move to the SD card');
    expect(posts(h).last, {'op': 'move', 'id': 'weather', 'place': 'card'});
    expect(find.text('done'), findsOneWidget);
    await choose(h, 'WEATHER', 'Remove');
    await h.tap(find.widgetWithText(FilledButton, 'Remove'));
    expect(posts(h).last, {'op': 'rm', 'id': 'weather'});
  });

  testWidgets('an app that the device needs has no Remove, one that cannot run no Open', (tester) async {
    final h = await open(tester);
    await h.tap(find.descendant(of: find.widgetWithText(ListTile, 'CLOCK'), matching: find.byIcon(Icons.more_vert)));
    expect(find.text('Move to the board'), findsOneWidget);
    expect(find.text('Remove'), findsNothing);
    expect(find.text('Open on the device'), findsNothing);
  });

  testWidgets('developer mode only goes off', (tester) async {
    final h = await open(tester);
    await h.scrollTo(find.byType(Switch));
    await h.tap(find.byType(Switch));
    expect(posts(h).last, {'op': 'dev', 'on': '0'});
  });

  testWidgets('installs the files of one app in the order of the board', (tester) async {
    final h = await open(tester);
    h.picked = [
      outgoing('icon.bin', [3]),
      outgoing('app.elf', [2]),
      outgoing('readme.md', [9]),
      outgoing('manifest.txt', utf8.encode('id=maze\r\nkind=am175\r\nname=MAZE\r\n')),
    ];
    await h.tap(find.byTooltip('Install an app file'));
    await h.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Board')));
    expect(posts(h).map((q) => q['file'] ?? q['op']), ['manifest.txt', 'app.elf', 'icon.bin', 'commit']);
    expect(posts(h).last, {'op': 'commit', 'id': 'maze', 'place': 'board'});
  });

  testWidgets('more signatures are optional, every other file is not', (tester) async {
    final h = await open(tester);
    h.picked = [
      for (final n in ['app.elf', 'sigs']) outgoing(n, [1]),
      outgoing('manifest.txt', utf8.encode('id=maze\n')),
    ];
    var refused = 'sigs';
    h.board.routes['/api/apps'] = (r) => json(
      r.method != 'POST'
          ? apps
          : r.url.queryParameters['file'] == refused
          ? '{"ok":false,"msg":"no"}'
          : '{"ok":true,"msg":"done"}',
    );
    Future<void> install() async {
      await h.tap(find.byTooltip('Install an app file'));
      await h.tap(find.descendant(of: find.byType(SimpleDialog), matching: find.text('Board')));
    }

    await install();
    expect(posts(h).map((q) => q['file'] ?? q['op']), ['manifest.txt', 'app.elf', 'sigs', 'commit']);
    refused = 'app.elf';
    await install();
    expect(posts(h).last['file'], 'app.elf');
  });

  testWidgets('what was typed in an account stays when the save fails', (tester) async {
    final h = await open(tester);
    await choose(h, 'WEATHER', 'Account');
    await tester.enterText(find.widgetWithText(TextField, 'Key'), 'long key');
    h.board.routes['/app/weather'] = (r) => r.method == 'POST' ? throw http.ClientException('gone') : json(accountPage);
    await h.tap(find.text('Save'));
    expect(find.text('The device does not answer.'), findsOneWidget);
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Key')).controller!.text, 'long key');
  });

  test('refuses files that are not one app for this kind of board', () async {
    final elf = outgoing('app.elf', [1]);
    for (final (files, why) in [
      ([elf], 'manifest.txt and app.elf'),
      ([elf, outgoing('manifest.txt', utf8.encode('name=X\n'))], 'has no id'),
      ([elf, outgoing('manifest.txt', utf8.encode('id=x\nkind=tab5\n'))], 'for tab5'),
    ]) {
      await expectLater(
        AppPackage.open(files, 'am175'),
        throwsA(isA<BoardError>().having((e) => e.message, 'message', contains(why))),
      );
    }
  });

  testWidgets('shows and saves the account of an app', (tester) async {
    final h = await open(tester);
    await choose(h, 'WEATHER', 'Account');
    expect(find.text('waiting for a key'), findsOneWidget);
    expect(find.text("L'Aquila"), findsOneWidget);
    expect(find.text('F'), findsOneWidget);
    expect(find.text('Saved. Type to change it.'), findsOneWidget);
    await tester.tapOnText(find.textRange.ofSubstring('https://weather.example/keys'));
    await h.tap(find.text('Log in on the web'));
    expect(opened.map((u) => u.toString()), ['https://weather.example/keys', 'https://weather.example/auth?a=1&b=2']);

    await tester.enterText(find.widgetWithText(TextField, 'Key'), 'a+b c');
    await h.tap(find.text('Save'));
    final saved = h.asked('/app/weather').where((r) => r.method == 'POST').single;
    expect(saved.bodyFields, {'city': "L'Aquila", 'key': 'a+b c', 'units': 'F'});
    await h.tap(find.text('Log out'));
    await h.tap(find.widgetWithText(FilledButton, 'Log out'));
    expect(h.asked('/app/weather').where((r) => r.method == 'POST').last.bodyFields, {'op': 'logout'});
  });

  test('an app without an account says so', () {
    expect(
      () => AppAccount.parse('<p class=i>No app with an account form here.</p>'),
      throwsA(isA<BoardError>().having((e) => e.message, 'message', contains('No app'))),
    );
  });
}
