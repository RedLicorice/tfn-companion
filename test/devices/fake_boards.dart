import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tfncompanion/devices/device.dart';
import 'package:tfncompanion/devices/store.dart';

import '../api/recorded.dart';

/// A board of the tests: answers at "host:port" of every address it has.
class FakeBoard {
  FakeBoard({this.id = boardId, this.name = 'TFN TEST', this.password, this.wifi = '192.0.2.10'});

  final String id;
  String name;
  String? password;
  String wifi;
  bool asleep = false;
  bool noPages = false;

  /// A firmware that cannot remove an app of the notifications.
  bool oldFilter = false;
  final List<http.Request> requests = [];

  /// What it answers at more paths.
  final Map<String, http.Response Function(http.Request r)> routes = {};

  Iterable<String> get paths => requests.map((r) => r.url.path);

  Future<http.Response> answer(http.Request r) {
    if (asleep) return Completer<http.Response>().future;
    requests.add(r);
    http.Response json(String s) => http.Response.bytes(utf8.encode(s), 200);
    if (r.url.path == '/api/pool') return Future.value(json(pool.replaceAll(boardId, id)));
    final auth = r.headers['Authorization'];
    if (password != null && auth != 'Basic ${base64Encode(utf8.encode('tfn:$password'))}') {
      return Future.value(http.Response('{"error":"login"}', 401));
    }
    if (routes[r.url.path] case final route?) return Future.value(route(r));
    return Future.value(switch (r.url.path) {
      '/api/boards' => json(boards.replaceAll('TFN TEST', name).replaceAll('192.0.2.10', wifi)),
      '/api/ctl' => json(ctl),
      '/api/notify/apps' when oldFilter && r.url.queryParameters['f'] == 'remove' => json(
        '{"ok":false,"msg":"f is on, list or off"}',
      ),
      '/api/notify/apps' || '/api/notify/dnd' => json(notifyApps),
      '/api/locate' => json('{"ok":true}'),
      '/' => noPages ? http.Response('{"ok":false,"msg":"busy"}', 500) : json(nav),
      _ => http.Response('Nothing matches the given URI', 404),
    });
  }
}

/// The network of the tests: boards by "host" or "host:port".
class FakeNetwork {
  final Map<String, FakeBoard> boards = {};

  http.Client client() => MockClient((r) {
    final board = boards[r.url.authority];
    if (board == null) throw http.ClientException('No route to host');
    return board.answer(r);
  });
}

class MemoryStore implements DeviceStore {
  MemoryStore([this.devices = const []]);
  List<Device> devices;
  final Map<String, String> passwords = {};

  @override
  Future<List<Device>> load() async => devices;

  @override
  Future<void> save(List<Device> devices) async => this.devices = devices;

  @override
  Future<String?> password(String id) async => passwords[id];

  @override
  Future<void> setPassword(String id, String? password) async =>
      password == null ? passwords.remove(id) : passwords[id] = password;
}
