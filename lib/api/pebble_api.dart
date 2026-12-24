import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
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

/// The cookie of a login to a board's web pages.
typedef Session = ({String name, String value});

/// A page of the board's own menu, as the firmware has it.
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

  void close() => _client.close();

  Uri uri(String path, [Map<String, String>? query]) =>
      base.resolve(path).replace(queryParameters: query == null || query.isEmpty ? null : query);

  Map<String, String> get _auth =>
      password == null ? const {} : {'Authorization': 'Basic ${base64Encode(utf8.encode('tfn:$password'))}'};

  Future<http.Response> _send(http.BaseRequest request, {Duration? limit, bool auth = true}) async {
    if (auth) request.headers.addAll(_auth);
    final http.Response r;
    final clock = Stopwatch()..start();
    // For the log of the iPhone: how the link does, with nothing private.
    void log(Object result) => debugPrint(
      'G-OS ${request.url.host == '127.0.0.1' ? 'Bluetooth' : 'network'} ${request.url.path} '
      '$result ${clock.elapsedMilliseconds} ms',
    );
    try {
      r = await _client.send(request).then(http.Response.fromStream).timeout(limit ?? timeout);
    } on Exception catch (e) {
      log(e.runtimeType);
      throw const Unreachable();
    }
    log('${r.statusCode} ${r.bodyBytes.length} B');
    if (r.statusCode == 401) throw const PasswordNeeded();
    if (r.statusCode == 429) throw PasswordWait(int.tryParse(r.headers['retry-after'] ?? '') ?? 60);
    return r;
  }

  Future<Map<String, dynamic>> _json(String path, [Map<String, String>? query]) async =>
      _decode(await _send(http.Request('GET', uri(path, query))));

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
    final j = await _json('/api/boards');
    if (j['me'] is! Map<String, dynamic>) throw const Unreachable('This is not a G-OS device.');
    return BoardInfo.fromJson(j);
  }

  Future<BoardControls> controls() async => BoardControls.fromJson(await _json('/api/ctl'));

  Future<BoardControls> _ctl(String key, Object value) async =>
      BoardControls.fromJson(await _json('/api/ctl', {key: '$value'}));

  Future<BoardControls> setBrightness(int v) => _ctl('bright', v);

  /// Also ends the mute.
  Future<BoardControls> setVolume(int v) => _ctl('vol', v);
  Future<BoardControls> setScreen(bool on) => _ctl('screen', on ? 1 : 0);
  Future<BoardControls> restart() => _ctl('reboot', 1);
  Future<BoardControls> powerOff() => _ctl('poweroff', 1);

  /// The firmware decodes %20 but not '+', which a query map would send.
  Future<BoardControls> openApp(String name) async => BoardControls.fromJson(
    _decode(await _send(http.Request('GET', base.resolve('/api/ctl?open=${Uri.encodeComponent(name)}')))),
  );

  /// The locate sound for some seconds, 0 to stop it.
  Future<void> locate(int seconds) => _json('/api/locate', {'secs': '$seconds'});

  Future<Notices> notices() async {
    final j = await _json('/api/notify/apps');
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

  Future<void> setFilter(String id, NoticeFilter f) => _json('/api/notify/apps', {'set': '1', 'id': id, 'f': f.name});

  /// Takes an app off the list. It comes back, with alerts, at its next notification.
  Future<void> removeNoticeApp(String id) async {
    try {
      await _json('/api/notify/apps', {'set': '1', 'id': id, 'f': 'remove'});
    } on BoardError {
      // The only reason to refuse an id that the board listed itself.
      throw const BoardError('The firmware of this device cannot remove apps yet. Update it.');
    }
  }

  Future<QuietHours> setQuiet(QuietHours q) async {
    final j = await _json('/api/notify/dnd', {
      'set': '1',
      'on': q.on ? '1' : '0',
      'from': '${q.from}',
      'to': '${q.to}',
    });
    return _quiet(j['dnd'] as Map<String, dynamic>);
  }

  /// The sections of the board's own page menu: each firmware lists what it has.
  Future<List<Section>> sections() async {
    final r = await _send(http.Request('GET', uri('/')));
    if (r.statusCode != 200) throw BoardError('The device refused its page (${r.statusCode}).');
    return parseSections(utf8.decode(r.bodyBytes, allowMalformed: true));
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

  /// The session cookie for the web view, null when the board has no password. Its name is the firmware's to choose.
  Future<Session?> login() async {
    if (password == null) return null;
    final request = http.Request('POST', uri('/login'))
      ..followRedirects = false
      ..bodyFields = {'p': password!, 'next': '/'};
    final r = await _send(request, auth: false);
    final cookie = RegExp(r'^\s*([^=;\s]+)=([^;]+)').firstMatch(r.headers['set-cookie'] ?? '');
    return cookie == null ? null : (name: cookie.group(1)!, value: cookie.group(2)!);
  }

  /// The bytes of a file the board serves, as they arrive.
  Future<http.StreamedResponse> download(Uri file) async {
    // The password goes with it.
    if (file.authority != base.authority) throw const BoardError('The file is not on this device.');
    final request = http.Request('GET', file)..headers.addAll(_auth);
    final http.StreamedResponse r;
    try {
      r = await _client.send(request).timeout(timeout);
    } on Exception {
      throw const Unreachable();
    }
    if (r.statusCode == 401) throw const PasswordNeeded();
    if (r.statusCode != 200) throw BoardError('The device refused the file (${r.statusCode}).');
    return r;
  }
}
