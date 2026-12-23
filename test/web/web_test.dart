import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tfncompanion/api/pebble_api.dart';
import 'package:tfncompanion/web/downloads.dart';
import 'package:tfncompanion/web/loopback.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('tfn'));
  tearDown(() => dir.deleteSync(recursive: true));

  group('downloads', () {
    final page = Uri.parse('http://127.0.0.1:5001');
    late List<http.BaseRequest> requests;
    PebbleApi api() {
      requests = [];
      return PebbleApi(
        Uri.parse('http://192.0.2.10'),
        password: 'secret',
        client: MockClient((r) async {
          requests.add(r);
          return http.Response('data', r.url.path.contains('gone') ? 404 : 200);
        }),
      );
    }

    Future<File> save(Map<String, String> m, [PebbleApi? a]) =>
        saveDownload(jsonEncode(m), page: page, api: a ?? api(), directory: dir);

    test('a file of the board keeps its address and gets the password', () async {
      final f = await save({'name': 'a b.txt', 'url': '$page/files?op=get&root=card&path=%2Fdir%2Fa%20b.txt'});
      expect(f.path, '${dir.path}/a b.txt');
      expect(f.readAsStringSync(), 'data');
      expect(requests.single.url.toString(), 'http://192.0.2.10/files?op=get&root=card&path=%2Fdir%2Fa%20b.txt');
      expect(requests.single.headers, contains('Authorization'));
    });

    test('a link without a name uses the file of its address', () async {
      expect((await save({'name': '', 'url': '$page/f/exports/my%20song.wav'})).path, '${dir.path}/my song.wav');
      expect((await save({'name': '', 'url': '$page/files?op=get&path=%2Fx%2Fy.bin'})).path, '${dir.path}/y.bin');
    });

    test('what the page made itself arrives as bytes', () async {
      final f = await save({
        'name': 'backup.json',
        'data': base64Encode([1, 2, 3]),
      });
      expect(f.readAsBytesSync(), [1, 2, 3]);
    });

    test('never asks another machine, never leaves the folder', () async {
      final a = api();
      await expectLater(save({'name': 'x', 'url': 'http://evil.example/x'}, a), throwsA(isA<BoardError>()));
      expect(requests, isEmpty);
      await save({'name': 'x', 'url': '$page//evil.example/x'}, a);
      expect(requests.single.url.host, '192.0.2.10');
      expect((await save({'name': '../../x', 'data': ''})).path, '${dir.path}/x');
      expect([fileName('..'), fileName(''), fileName('a/')], ['download', 'download', 'download']);
    });

    test('a transfer that stalls ends with an error', () async {
      final a = PebbleApi(
        Uri.parse('http://192.0.2.10'),
        timeout: const Duration(milliseconds: 50),
        client: MockClient.streaming((_, _) async {
          final body = StreamController<List<int>>()..add([1]);
          return http.StreamedResponse(body.stream, 200);
        }),
      );
      await expectLater(
        save({'name': 'x', 'url': '$page/f/x'}, a).timeout(const Duration(seconds: 2)),
        throwsA(isA<Unreachable>()),
      );
    });

    test('a refused file is an error, not a saved page', () async {
      await expectLater(save({'name': 'x', 'url': '$page/f/gone'}), throwsA(isA<BoardError>()));
    });
  });

  group('loopback', () {
    test('carries requests, large answers and web sockets', () async {
      final board = await HttpServer.bind('127.0.0.1', 0);
      final big = List.filled(3 * 1024 * 1024, 65);
      board.listen((r) async {
        if (r.uri.path == '/ws') {
          final ws = await WebSocketTransformer.upgrade(r);
          ws.listen((m) => ws.add('echo $m'));
        } else {
          r.response.add(big);
          await r.response.close();
        }
      });
      final loop = await Loopback.open(Uri.parse('http://127.0.0.1:${board.port}'));
      expect((await http.get(loop.base.resolve('/big'))).bodyBytes.length, big.length);
      final ws = await WebSocket.connect('ws://127.0.0.1:${loop.base.port}/ws');
      ws.add('hi');
      expect(await ws.first, 'echo hi');
      await loop.close();
      await board.close(force: true);
    });

    test('a board that is gone closes the connection', () async {
      final free = await ServerSocket.bind('127.0.0.1', 0);
      final port = free.port;
      await free.close();
      final loop = await Loopback.open(Uri.parse('http://127.0.0.1:$port'));
      await expectLater(http.get(loop.base), throwsA(isA<http.ClientException>()));
      await loop.close();
    });
  });
}
