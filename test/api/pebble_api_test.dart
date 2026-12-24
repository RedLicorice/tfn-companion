import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tfncompanion/api/pebble_api.dart';

import 'recorded.dart';

void main() {
  late List<http.Request> requests;

  PebbleApi api(String body, {int status = 200, String? password, Map<String, String> headers = const {}}) {
    requests = [];
    return PebbleApi(
      Uri.parse('http://192.0.2.10'),
      password: password,
      client: MockClient((r) async {
        requests.add(r);
        return http.Response.bytes(utf8.encode(body), status, headers: headers);
      }),
    );
  }

  test('reads the board and its neighbours', () async {
    final info = await api(boards).info();
    expect((info.name, info.battery, info.charging, info.firmware), ('TFN TEST', 73, false, 'DEV-1'));
    expect(info.neighbours, [(name: 'KITCHEN', ip: '192.0.2.11')]);
  });

  test('changes a level and reads the answer', () async {
    final c = await api(ctl).setVolume(80);
    expect(requests.single.url.toString(), 'http://192.0.2.10/api/ctl?vol=80');
    expect((c.brightness, c.volume, c.screenOn, c.apps.length), (60, 105, false, 3));
  });

  test('app names keep their spaces as %20, which the firmware decodes', () async {
    await api(ctl).openApp('CAMERA REMOTE');
    expect(requests.single.url.toString(), 'http://192.0.2.10/api/ctl?open=CAMERA%20REMOTE');
  });

  test('lists the sections of the board menu only', () {
    final s = PebbleApi.parseSections(nav);
    expect(s.map((e) => e.path), ['/files', '/', '/#midi', '/walkie', '/apps', '/companions', '/pad']);
    expect(s[3].title, 'Walkie & friends');
    expect(PebbleApi.parseSections('<p>nothing</p>'), isEmpty);
  });

  test('reads and sets notification filters', () async {
    final n = await api(notifyApps).notices();
    expect(n.apps.map((a) => (a.name, a.filter)), [('Messages', NoticeFilter.on), ('Chat', NoticeFilter.list)]);
    expect((n.quiet.on, n.quiet.from, n.quiet.to), (true, 1320, 420));
    await api('{"ok":true}').setFilter('com.example.chat', NoticeFilter.off);
    expect(requests.single.url.queryParameters, {'set': '1', 'id': 'com.example.chat', 'f': 'off'});
  });

  test('removes an app of the notifications, or says that the firmware is too old', () async {
    await api('{"ok":true}').removeNoticeApp('com.example.chat');
    expect(requests.single.url.path, '/api/notify/apps');
    expect(requests.single.url.queryParameters, {'set': '1', 'id': 'com.example.chat', 'f': 'remove'});
    await expectLater(
      api('{"ok":false,"msg":"f is on, list or off"}').removeNoticeApp('x'),
      throwsA(isA<BoardError>().having((e) => e.message, 'message', contains('Update'))),
    );
  });

  test('the identity is asked without the password, everything else with it', () async {
    expect(await api(pool, password: 'pé w').identity(), boardId);
    expect(requests.single.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
    await api(ctl, password: 'pé w').controls();
    final header = requests.single.headers['Authorization']!;
    expect(utf8.decode(base64Decode(header.substring(6))), 'tfn:pé w');
  });

  test('says what went wrong', () async {
    await expectLater(api('{"error":"login"}', status: 401).info(), throwsA(isA<PasswordNeeded>()));
    await expectLater(
      api('{"error":"wait"}', status: 429, headers: {'retry-after': '32'}).info(),
      throwsA(isA<PasswordWait>().having((e) => e.seconds, 'seconds', 32)),
    );
    await expectLater(api('<html>a router</html>').info(), throwsA(isA<Unreachable>()));
    await expectLater(api('[]').identity(), throwsA(isA<Unreachable>()));
    await expectLater(api('{"hello":1}').identity(), throwsA(isA<Unreachable>()));
    await expectLater(api('Nothing matches', status: 404).notices(), throwsA(isA<BoardError>()));
    await expectLater(
      api('{"ok":false,"msg":"no such app"}').setFilter('x', NoticeFilter.on),
      throwsA(isA<BoardError>().having((e) => e.message, 'message', 'no such app')),
    );
  });

  test('gives up on a device that never answers', () async {
    final a = PebbleApi(
      Uri.parse('http://192.0.2.10'),
      timeout: const Duration(milliseconds: 20),
      client: MockClient((_) => Completer<http.Response>().future),
    );
    await expectLater(a.info().timeout(const Duration(seconds: 1)), throwsA(isA<Unreachable>()));
  });

  test('saves a file with and without someone who watches', () async {
    final folder = Directory.systemTemp.createTempSync('g-os-test');
    addTearDown(() => folder.deleteSync(recursive: true));
    for (final watcher in [null, Transfer()]) {
      final to = File('${folder.path}/x');
      await api('hello', headers: {'x-file-size': '5'}).download('/files', to, transfer: watcher);
      expect(to.readAsStringSync(), 'hello');
      expect(watcher?.progress.value.done ?? 1, 1);
      await expectLater(
        api('hel', headers: {'x-file-size': '5'}).download('/files', to, transfer: watcher),
        throwsA(isA<Unreachable>()),
      );
      expect(to.existsSync(), isFalse);
    }
  });
}
