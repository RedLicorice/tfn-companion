import 'pebble_api.dart';

enum UpdateState { idle, checking, latest, ready, loading, failed }

/// What the firmware of a board says about its own updates.
class FirmwareUpdate {
  const FirmwareUpdate({
    required this.can,
    required this.state,
    required this.daily,
    required this.atNight,
    required this.checked,
    required this.version,
    required this.offered,
    required this.message,
    required this.server,
    required this.notes,
    required this.done,
    required this.size,
  });

  factory FirmwareUpdate.fromJson(Map<String, dynamic> j) => FirmwareUpdate(
    can: j['can'] as bool? ?? false,
    state: UpdateState.values.asNameMap()[j['state']] ?? UpdateState.idle,
    daily: j['auto'] as bool? ?? false,
    atNight: j['night'] as bool? ?? false,
    checked: switch (j['checked']) {
      final int s when s > 0 => DateTime.fromMillisecondsSinceEpoch(s * 1000),
      _ => null,
    },
    version: j['ver'] as String? ?? '',
    offered: j['new'] as String? ?? '',
    message: j['msg'] as String? ?? '',
    server: j['url'] as String? ?? '',
    notes: j['notes'] as String? ?? '',
    done: j['done'] as int? ?? 0,
    size: j['size'] as int? ?? 0,
  );

  /// False for a build that checks no signature, or that has no server.
  final bool can;
  final UpdateState state;
  final bool daily;
  final bool atNight;

  /// The last answer of the server, null before the first.
  final DateTime? checked;
  final String version;
  final String offered;
  final String message;

  /// Where it looks: one address, or two with a comma.
  final String server;
  final String notes;
  final int done;
  final int size;

  /// 0 to 1, null when the firmware does not tell.
  double? get progress => size > 0 && done > 0 ? (done / size).clamp(0, 1).toDouble() : null;

  /// It reads the public server, which works everywhere.
  bool get isPublic => server.split(',').any((s) => s.trim() == publicServer);

  /// The firmware of G-OS on GitHub Pages, signed: next to the store.
  static const publicServer = 'https://redlicorice.github.io/thinG-OS-apps/firmware';

  /// When a DEV-yymmddhhmmss-... build was made (its name has UTC), null for another name.
  static DateTime? builtAt(String version) {
    final m = RegExp(r'^DEV-(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)').firstMatch(version);
    if (m == null) return null;
    final [y, mo, d, h, mi, s] = [for (var i = 1; i <= 6; i++) int.parse(m.group(i)!)];
    return DateTime.utc(2000 + y, mo, d, h, mi, s).toLocal();
  }
}

/// `/api/update` (updater.c). The board downloads its firmware itself; the app only asks for it.
extension UpdateApi on PebbleApi {
  Future<FirmwareUpdate> update() async => FirmwareUpdate.fromJson(await getJson('/api/update'));

  Future<FirmwareUpdate> _set(String query) async => FirmwareUpdate.fromJson(await post('/api/update?$query'));

  Future<FirmwareUpdate> checkForUpdate() => _set('check=1');
  Future<FirmwareUpdate> installUpdate() => _set('install=1');
  Future<FirmwareUpdate> setDailyCheck(bool on) => _set('auto=${on ? 1 : 0}');
  Future<FirmwareUpdate> setNightInstall(bool on) => _set('night=${on ? 1 : 0}');

  /// The address goes as it is: the firmware does not decode it.
  Future<FirmwareUpdate> usePublicServer() => _set('url=${FirmwareUpdate.publicServer}');

  /// Each change of the state, as the JSON of `/api/update`.
  Uri get updateSocket => uri('/api/update/ws').replace(scheme: 'ws');
}
