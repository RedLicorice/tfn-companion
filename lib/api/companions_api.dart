import 'dart:convert';
import 'dart:typed_data';

import 'pebble_api.dart';

/// A small board paired with a G-OS device, and what is wired to it.
typedef Companion = ({String name, String mac, String chip, String firmware, List<String> modules});

typedef RemoteKey = ({String name, String code, List<int> raw});

/// A remote of the CONTROL app with the keys it learned.
typedef Remote = ({String name, String led, List<RemoteKey> keys});

const _roles = [
  '',
  'IR receiver',
  'IR LED',
  '315 receiver',
  '315 transmitter',
  '433 receiver',
  '433 transmitter',
  'Relay',
  'Output', //
  'Button', 'Motion', 'Contact', 'Analog',
];
const _chips = ['?', 'ESP32', 'ESP32-S3', 'ESP32-C3', 'ESP32-C6', 'ESP32-S2'];
const _irKinds = [
  'UNKNOWN', 'NEC', 'ONKYO', 'APPLE', 'SAMSUNG', 'SAMSUNG48', 'LG', 'SONY', 'RC5', 'RC6', 'PANASONIC', 'KASEIKYO', //
  'DENON KASEIKYO', 'SHARP KASEIKYO', 'JVC KASEIKYO', 'MITSUBISHI KASEIKYO', 'JVC', 'DENON', 'SHARP', 'BOSEWAVE',
  'WHYNTER', 'PULSE DISTANCE', 'PULSE WIDTH',
];
const _rfKinds = ['-', 'RCSWITCH', 'PWM', 'PPM', 'MANCHESTER', 'NRZ', 'RAW'];
const _actions = ['On / off', 'On', 'Off', 'Press for 0.5 s'];

String _at(List<String> words, int i) => i < words.length ? words[i] : '?';

/// Reads the little-endian records of the firmware one after the other. Past the end it throws a [RangeError].
class _Bytes {
  _Bytes(this.data, [this.at = 0]) : _view = ByteData.sublistView(data);

  final Uint8List data;
  final ByteData _view;
  int at;

  int u8() => data[at++];
  int u16() => _view.getUint16((at += 2) - 2, Endian.little);
  int u32() => _view.getUint32((at += 4) - 4, Endian.little);
  Uint8List take(int n) => Uint8List.sublistView(data, at, at += n);

  /// [n] bytes with a text that a 0 ends.
  String text(int n) => utf8.decode(take(n).takeWhile((b) => b != 0).toList(), allowMalformed: true);
  String mac() => take(6).map(_hex).join(':');
  String hex(int n) => take(n).map(_hex).join();

  /// The times of a signal in microseconds: positive for on, negative for off.
  List<int> signal(int n) => [
    for (var i = 0; i < n; i++)
      if (u16() case final v) v & 0x8000 != 0 ? v & 0x7fff : -(v & 0x7fff),
  ];

  static String _hex(int b) => b.toRadixString(16).padLeft(2, '0').toUpperCase();
}

/// `/data/companions.bin` (tc_master.c tcm_save): 'T' 'M' version count, then records of 48 (version 1) or 136 bytes.
List<Companion> parseCompanions(Uint8List? file) {
  if (file == null || file.length < 4 || file[0] != 0x54 || file[1] != 0x4d) return const [];
  final size = file[2] == 1 ? 48 : 136;
  return [
    for (var i = 0; i < file[3] && 4 + (i + 1) * size <= file.length; i++)
      _companion(Uint8List.sublistView(file, 4 + i * size, 4 + (i + 1) * size)),
  ];
}

Companion _companion(Uint8List r) {
  // Version 2 ends with what the companion told about itself, when it did.
  final told = r.length > 48 && r[48] != 0;
  return (
    mac: _Bytes(r).mac(),
    name: _Bytes(r, 6).text(17),
    chip: _at(_chips, r[39]),
    firmware: told ? '${_Bytes(r, 50).u16()}' : '',
    modules: [
      if (told)
        for (var k = 0; k < r[103] && k < 8; k++)
          if (_Bytes(r, 104 + k * 4) case final w)
            if ((w.u8(), w.u8(), w.u8()) case (final pin, final role, final flags))
              '${_at(_roles, role)} on GPIO $pin${flags & 1 != 0 ? ' (inverted)' : ''}',
    ],
  );
}

/// `/data/remote.bin` (apps/control/rm_store.inc), version 1 or 2. Null when it is not such a file, or cut short.
List<Remote>? parseRemotes(Uint8List? file) {
  if (file == null) return const [];
  if (file.length < 5) return null;
  final b = _Bytes(file);
  final magic = b.u32();
  if (magic != 0x524d3101 && magic != 0x524d3102) return null;
  try {
    return [for (var n = b.u8(); n > 0; n--) _remote(b, magic == 0x524d3102)];
  } on RangeError {
    return null;
  }
}

Remote _remote(_Bytes b, bool v2) {
  final name = b.text(24);
  b.take(6);
  final led = b.u8();
  final count = b.u8();
  return (
    name: name,
    led: led == 255 ? '' : 'IR LED on GPIO $led',
    keys: [for (var i = 0; i < count; i++) _key(b, v2)],
  );
}

RemoteKey _key(_Bytes b, bool v2) {
  final name = b.text(20);
  final kind = v2 ? b.u8() : 0;
  if (kind == 0) return _infrared(b, name);
  final mac = b.mac();
  final pin = b.u8();
  final what = b.u8();
  if (kind == 1) return (name: name, code: 'Switch: ${_at(_actions, what)}, GPIO $pin of $mac', raw: const []);
  if (kind == 2) return (name: name, code: 'Sensor: GPIO $pin of $mac', raw: const []);
  final record = _Bytes(b.take(28));
  final coding = record.u8();
  final protocol = record.u8();
  final bits = record.u16();
  final code = record.hex((bits + 7) ~/ 8);
  record.at = 20;
  final time = record.u16();
  record.at = 24;
  final gap = record.u32();
  return (
    name: name,
    code:
        'Radio ${what != 0 ? 315 : 433} MHz, ${_at(_rfKinds, coding)}${coding == 1 ? ' $protocol' : ''}, $bits bits '
        '$code, $time us, gap $gap us (GPIO $pin of $mac)',
    raw: b.signal(b.u16()),
  );
}

RemoteKey _infrared(_Bytes b, String name) {
  final record = _Bytes(b.take(64));
  final protocol = record.u8();
  record.at = 2;
  final bits = record.u16();
  String hex(int v) => '0x${v.toRadixString(16).toUpperCase()}';
  final address = hex(record.u32());
  final command = hex(record.u32());
  record.at = 16;
  final code = record.hex((bits + 7) ~/ 8);
  final khz = b.u8();
  final raw = b.signal(b.u16());
  return (
    name: name,
    code: raw.isEmpty
        ? 'IR ${_at(_irKinds, protocol)}, address $address, command $command, $bits bits $code, $khz kHz'
        : 'IR, an exact copy (${raw.length} times), $khz kHz',
    raw: raw,
  );
}

/// The two files of the companions of a board, as the board has them.
class CompanionFiles {
  const CompanionFiles({this.companions, this.remotes});

  /// Reads a backup made here or on the board's web page. Throws a [BoardError] when it is none.
  factory CompanionFiles.fromBackup(String text) {
    final Object? j;
    try {
      j = jsonDecode(text);
      if (j is! Map<String, dynamic> || j['tfn_companion_backup'] == null) {
        throw const BoardError('This is not a backup of the companions.');
      }
      final backup = j;
      Uint8List? file(String key) => switch (backup[key]) {
        null => null,
        final String data => base64Decode(data),
        _ => throw const FormatException(),
      };
      return CompanionFiles(companions: file('companions'), remotes: file('remotes'));
    } on FormatException {
      throw const BoardError('This is not a backup file.');
    }
  }

  final Uint8List? companions;
  final Uint8List? remotes;

  List<Companion> get paired => parseCompanions(companions);
  List<Remote>? get learned => parseRemotes(remotes);

  /// The format of the board's web page (main/web/comp.html), with a part that a person can read.
  String toBackup(DateTime now) => const JsonEncoder.withIndent(' ').convert({
    'tfn_companion_backup': 1,
    'made': now.toUtc().toIso8601String(),
    'readable': {
      'companions': [
        for (final c in paired) {'mac': c.mac, 'name': c.name, 'chip': c.chip, 'fw': c.firmware, 'mods': c.modules},
      ],
      'remotes': [
        for (final r in learned ?? const <Remote>[])
          {
            'name': r.name,
            'ir': r.led,
            'keys': [
              for (final k in r.keys) {'name': k.name, 'what': k.code, if (k.raw.isNotEmpty) 'raw': k.raw},
            ],
          },
      ],
    },
    'companions': companions == null ? null : base64Encode(companions!),
    'remotes': remotes == null ? null : base64Encode(remotes!),
  });
}

/// `/api/comp` (web_comp.c).
extension CompanionsApi on PebbleApi {
  Future<CompanionFiles> companionFiles() async => CompanionFiles(
    companions: await getBytes('/api/comp', {'f': 'companions'}),
    remotes: await getBytes('/api/comp', {'f': 'remotes'}),
  );

  /// Replaces what the board has. It refuses while COMPANIONS or CONTROL is open on it.
  Future<void> restoreCompanions(CompanionFiles files) async {
    for (final (name, data) in [('remotes', files.remotes), ('companions', files.companions)]) {
      if (data == null) continue;
      await post('/api/comp', query: {'f': name}, body: Stream.value(data), length: data.length);
    }
  }
}
