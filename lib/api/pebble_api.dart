import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show Uint8List, ValueNotifier, debugPrint;
import 'package:http/http.dart' as http;

/// Why a call to a board failed.
sealed class PebbleException implements Exception {
  const PebbleException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The board needs its web password, or the saved one is wrong.
class PasswordNeeded extends PebbleException {
  const PasswordNeeded() : super('This device needs its web password.');
}

/// Too many wrong passwords: the board refuses for a while.
class PasswordWait extends PebbleException {
  const PasswordWait(this.seconds) : super('Too many wrong passwords: wait $seconds s.');
  final int seconds;
}

/// The board does not answer, or not as a G-OS board.
class Unreachable extends PebbleException {
  const Unreachable([super.message = 'The device does not answer.']);
}

/// The board answered with an error of its own.
class BoardError extends PebbleException {
  const BoardError(super.message);
}

/// The user stopped a transfer.
class Cancelled extends PebbleException {
  const Cancelled() : super('Stopped.');
}

/// A file on its way to or from a board: how far it is, and the way to stop it.
class Transfer {
  /// What moves now, and how much of it (0 to 1, null when unknown).
  final progress = ValueNotifier<({String what, double? done})>((what: '', done: null));
  final _stop = Completer<void>();

  void cancel() {
    if (!_stop.isCompleted) _stop.complete();
  }

  bool get cancelled => _stop.isCompleted;

  void _moved(String what, int bytes, int? of) =>
      progress.value = (what: what, done: of == null || of == 0 ? null : (bytes / of).clamp(0, 1).toDouble());
}

/// `/api/boards`: the board itself, and the boards it hears on its networks.
class BoardInfo {
  BoardInfo({
    required this.name,
    required this.ip,
    required this.app,
    required this.screenOn,
    required this.model,
    required this.firmware,
    required this.battery,
    required this.charging,
    required this.neighbours,
  });

  factory BoardInfo.fromJson(Map<String, dynamic> j) {
    final me = j['me'] as Map<String, dynamic>;
    return BoardInfo(
      name: me['name'] as String? ?? '',
      ip: me['ip'] as String? ?? '',
      app: me['app'] as String? ?? '',
      screenOn: me['screen'] == 'on',
      model: me['board'] as String? ?? '',
      firmware: me['ver'] as String? ?? '',
      battery: me['bat'] as int? ?? -1,
      charging: me['chg'] as bool? ?? false,
      neighbours: [
        for (final n in j['lan'] as List? ?? const [])
          (name: (n as Map)['name'] as String? ?? '', ip: n['ip'] as String? ?? ''),
      ],
    );
  }

  final String name;

  /// Its Wi-Fi address, "" or 0.0.0.0 without Wi-Fi.
  final String ip;
  final String app;
  final bool screenOn;
  final String model;
  final String firmware;

  /// Per cent, -1 without a battery.
  final int battery;
  final bool charging;
  final List<({String name, String ip})> neighbours;

  bool get hasWifi => ip.isNotEmpty && ip != '0.0.0.0';
}

/// `/api/ctl`: the levels and the apps of the board.
class BoardControls {
  BoardControls({
    required this.app,
    required this.screenOn,
    required this.brightness,
    required this.volume,
    required this.muted,
    required this.apps,
  });

  factory BoardControls.fromJson(Map<String, dynamic> j) => BoardControls(
    app: j['app'] as String? ?? '',
    screenOn: j['screen'] == 'on',
    brightness: j['bright'] as int? ?? minBrightness,
    volume: j['vol'] as int? ?? 0,
    muted: j['mute'] as bool? ?? false,
    apps: [for (final a in j['apps'] as List? ?? const []) a as String],
  );

  static const minBrightness = 10;
  static const maxBrightness = 255;

  /// AUDIO_VOL_MAX of the firmware: above 100 it amplifies.
  static const maxVolume = 125;

  final String app;
  final bool screenOn;
  final int brightness;
  final int volume;
  final bool muted;
  final List<String> apps;
}

/// What the board does with the notices of one iPhone app.
enum NoticeFilter { on, list, off }

class NoticeApp {
  NoticeApp({required this.id, required this.name, required this.count, required this.filter});

  final String id;
  final String name;
  final int count;
  final NoticeFilter filter;
}

/// Do not disturb: minutes after midnight, the window may cross midnight.
class QuietHours {
  const QuietHours({required this.on, required this.from, required this.to});

  final bool on;
  final int from;
  final int to;
}

typedef Notices = ({List<NoticeApp> apps, QuietHours quiet});

/// An entry of the board's own menu, as the firmware has it.
typedef Section = ({String title, String path});

/// The web API of one G-OS board (tfn-os/main/web_*.c), at [base], with the web password when it has one.
class PebbleApi {
  PebbleApi(this.base, {this.password, http.Client? client, this.timeout = const Duration(seconds: 15)})
    : _client = client ?? http.Client();

  final Uri base;
  final String? password;

  /// Bluetooth is slow (~20 KB/s) and the board answers one request at a time.
  final Duration timeout;
  final http.Client _client;

  /// The commands and transfers that run now.
  int running = 0;

  void close() => _client.close();

  /// Spaces go as %20: parts of the firmware do not decode a '+'.
  Uri uri(String path, [Map<String, String> query = const {}]) => base
      .resolve(path)
      .replace(
        query: query.isEmpty ? null : query.entries.map((e) => '${e.key}=${Uri.encodeComponent(e.value)}').join('&'),
      );

  /// The password, for a request that this class does not send itself (the walkie's socket).
  Map<String, String> get authorization =>
      password == null ? const {} : {'Authorization': 'Basic ${base64Encode(utf8.encode('tfn:$password'))}'};

  Future<http.Response> _send(http.BaseRequest request, {Duration? limit, bool auth = true}) async {
    if (auth) request.headers.addAll(authorization);
    final http.Response r;
    final clock = Stopwatch()..start();
    // For the log of the iPhone: how the link does, with nothing private.
    void log(Object result) => debugPrint(
      'G-OS ${request.url.host == '127.0.0.1' ? 'Bluetooth' : 'network'} ${request.url.path} '
      '$result ${clock.elapsedMilliseconds} ms',
    );
    try {
      r = await _client.send(request).then(http.Response.fromStream).timeout(limit ?? timeout);
    } on http.RequestAbortedException {
      throw const Cancelled();
    } on Exception catch (e) {
      log(e.runtimeType);
      throw const Unreachable();
    }
    log('${r.statusCode} ${r.bodyBytes.length} B');
    if (r.statusCode == 401) throw const PasswordNeeded();
    if (r.statusCode == 429) throw PasswordWait(int.tryParse(r.headers['retry-after'] ?? '') ?? 60);
    return r;
  }

  /// A GET that answers with JSON; "ok": false becomes a [BoardError] with the board's words.
  Future<Map<String, dynamic>> getJson(String path, [Map<String, String> query = const {}]) async =>
      _decode(await _send(http.Request('GET', uri(path, query))));

  /// A page of the board, for what no JSON route tells.
  Future<String> getPage(String path) async {
    final r = await _send(http.Request('GET', uri(path)));
    if (r.statusCode != 200) throw BoardError('The device refused its page (${r.statusCode}).');
    return utf8.decode(r.bodyBytes, allowMalformed: true);
  }

  /// A small file of the board, null when it has none.
  Future<Uint8List?> getBytes(String path, [Map<String, String> query = const {}]) async {
    final r = await _send(http.Request('GET', uri(path, query)));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw BoardError('The device refused the file (${r.statusCode}).');
    return r.bodyBytes;
  }

  /// A GET or a form that the board answers with a redirect to a page nobody needs here.
  Future<void> command(String path, {Map<String, String>? form}) async {
    final request = http.Request(form == null ? 'GET' : 'POST', uri(path))..followRedirects = false;
    if (form != null) request.bodyFields = form;
    final r = await _send(request);
    if (r.statusCode >= 400) throw BoardError(_words(r));
  }

  static String _words(http.Response r) {
    final text = utf8.decode(r.bodyBytes, allowMalformed: true).trim();
    return text.isEmpty || text.length > 200 ? 'The device refused (${r.statusCode}).' : text;
  }

  /// Sends [length] bytes of [body]; [what] names them in the progress of [transfer]. Answers JSON, or plain words
  /// when the board has no more to say (then the map is empty). The board may need [work] more for its own part.
  Future<Map<String, dynamic>> post(
    String path, {
    Map<String, String> query = const {},
    Stream<List<int>> body = const Stream.empty(),
    int length = 0,
    String what = '',
    Transfer? transfer,
    Duration work = Duration.zero,
  }) async {
    final request = http.AbortableStreamedRequest('POST', uri(path, query), abortTrigger: transfer?._stop.future)
      ..contentLength = length;
    var sent = 0;
    transfer?._moved(what, 0, length);
    unawaited(
      request.sink
          .addStream(
            body.map((b) {
              sent += b.length;
              transfer?._moved(what, sent, length);
              return b;
            }),
          )
          .whenComplete(request.sink.close),
    );
    final r = await _send(request, limit: timeout + work + Duration(seconds: length ~/ _slowest));
    if (r.statusCode >= 400) throw BoardError(_words(r));
    return r.bodyBytes.isNotEmpty && r.bodyBytes.first == 0x7b ? _decode(r) : const {};
  }

  /// A file on its way may stand still this long: the board's Wi-Fi often does, and then goes on.
  static const _stall = Duration(seconds: 30);

  /// Bytes per second: a link slower than this counts as gone.
  static const _slowest = 4000;

  static Map<String, dynamic> _decode(http.Response r) {
    final Object? j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      throw r.statusCode == 404
          ? const BoardError('This device has no such function.')
          : const Unreachable('The device sent an unexpected answer.');
    }
    if (j is! Map<String, dynamic>) throw const Unreachable('The device sent an unexpected answer.');
    if (j['ok'] == false) throw BoardError(j['msg'] as String? ?? 'The device refused.');
    return j;
  }

  /// The board's id, which never changes. Public: sent without the password, so it is safe to ask an address that
  /// may now belong to another machine.
  Future<String> identity({Duration? limit}) async {
    final j = _decode(await _send(http.Request('GET', uri('/api/pool')), limit: limit, auth: false));
    final id = j['id'];
    if (id is! String || id.isEmpty) throw const Unreachable('This is not a G-OS device.');
    return id;
  }

  Future<BoardInfo> info() async {
    final j = await getJson('/api/boards');
    if (j['me'] is! Map<String, dynamic>) throw const Unreachable('This is not a G-OS device.');
    return BoardInfo.fromJson(j);
  }

  Future<BoardControls> controls() async => BoardControls.fromJson(await getJson('/api/ctl'));

  Future<BoardControls> _ctl(String key, Object value) async =>
      BoardControls.fromJson(await getJson('/api/ctl', {key: '$value'}));

  Future<BoardControls> setBrightness(int v) => _ctl('bright', v);

  /// Also ends the mute.
  Future<BoardControls> setVolume(int v) => _ctl('vol', v);
  Future<BoardControls> setScreen(bool on) => _ctl('screen', on ? 1 : 0);
  Future<BoardControls> restart() => _ctl('reboot', 1);
  Future<BoardControls> powerOff() => _ctl('poweroff', 1);

  Future<BoardControls> openApp(String name) => _ctl('open', name);

  /// The locate sound for some seconds, 0 to stop it.
  Future<void> locate(int seconds) => getJson('/api/locate', {'secs': '$seconds'});

  Future<Notices> notices() async {
    final j = await getJson('/api/notify/apps');
    return (
      apps: [
        for (final a in j['apps'] as List? ?? const [])
          NoticeApp(
            id: (a as Map)['id'] as String,
            // iOS puts direction marks in some names.
            name: (a['name'] as String? ?? '').replaceAll(RegExp('[\u200e\u200f\u202a-\u202e]'), ''),
            count: a['n'] as int? ?? 0,
            filter: NoticeFilter.values.asNameMap()[a['f']] ?? NoticeFilter.on,
          ),
      ],
      quiet: _quiet(j['dnd'] as Map<String, dynamic>),
    );
  }

  static QuietHours _quiet(Map<String, dynamic> j) =>
      QuietHours(on: j['on'] as bool? ?? false, from: j['from'] as int? ?? 0, to: j['to'] as int? ?? 0);

  Future<void> setFilter(String id, NoticeFilter f) => getJson('/api/notify/apps', {'set': '1', 'id': id, 'f': f.name});

  /// Takes an app off the list. It comes back, with alerts, at its next notification.
  Future<void> removeNoticeApp(String id) async {
    try {
      await getJson('/api/notify/apps', {'set': '1', 'id': id, 'f': 'remove'});
    } on BoardError {
      // The only reason to refuse an id that the board listed itself.
      throw const BoardError('The firmware of this device cannot remove apps yet. Update it.');
    }
  }

  Future<QuietHours> setQuiet(QuietHours q) async {
    final j = await getJson('/api/notify/dnd', {
      'set': '1',
      'on': q.on ? '1' : '0',
      'from': '${q.from}',
      'to': '${q.to}',
    });
    return _quiet(j['dnd'] as Map<String, dynamic>);
  }

  /// The sections of the board's own page menu: each firmware lists what it has.
  Future<List<Section>> sections() async {
    return parseSections(await getPage('/'));
  }

  static final _nav = RegExp('<nav>(.*?)</nav>', dotAll: true);
  static final _link = RegExp('<a href=[\'"]?(/[^\'" >]*)[\'"]?[^>]*>(.*?)</a>', dotAll: true);

  static List<Section> parseSections(String html) {
    final nav = _nav.firstMatch(html)?.group(1) ?? '';
    return [
      for (final m in _link.allMatches(nav))
        (path: m.group(1)!, title: m.group(2)!.replaceAll('&amp;', '&').replaceAll(RegExp('<[^>]*>'), '').trim()),
    ];
  }

  /// Saves a file of the board as [to]. [size] is its length, when the caller knows it; the board's own word wins.
  /// Nothing stays of a file that did not come whole.
  Future<void> download(
    String path,
    File to, {
    Map<String, String> query = const {},
    String what = '',
    int? size,
    Transfer? transfer,
  }) async {
    final request = http.AbortableRequest('GET', uri(path, query), abortTrigger: transfer?._stop.future)
      ..headers.addAll(authorization);
    transfer?._moved(what, 0, size);
    try {
      final r = await _client.send(request).timeout(timeout);
      if (r.statusCode == 401) throw const PasswordNeeded();
      if (r.statusCode != 200) {
        throw BoardError(r.statusCode == 404 ? 'The file is gone.' : 'The device refused the file (${r.statusCode}).');
      }
      final length = int.tryParse(r.headers['x-file-size'] ?? '') ?? r.contentLength ?? size;
      var got = 0;
      await r.stream
          .timeout(_stall)
          .map((b) {
            got += b.length;
            transfer?._moved(what, got, length);
            return b;
          })
          .pipe(to.openWrite());
      final told = int.tryParse(r.headers['x-file-size'] ?? '');
      if (told != null && got != told) throw const Unreachable('The device stopped in the middle of the file.');
    } on Exception catch (e) {
      if (to.existsSync()) to.deleteSync();
      if (e is http.RequestAbortedException || (transfer?.cancelled ?? false)) throw const Cancelled();
      if (e is PebbleException) rethrow;
      throw const Unreachable('The device stopped in the middle of the file.');
    }
  }
}
