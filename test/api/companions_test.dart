import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tfncompanion/api/companions_api.dart';
import 'package:tfncompanion/api/pebble_api.dart';

import 'companion_files.dart';

void main() {
  test('reads the paired companions', () {
    final c = parseCompanions(companionsFile()).single;
    expect((c.name, c.mac, c.chip, c.firmware), ('LAMP', 'C4:9E:7E:10:BE:BC', 'ESP32-C3', '300'));
    expect(c.modules, ['IR LED on GPIO 4', 'Relay on GPIO 5 (inverted)']);
    expect(parseCompanions(null), isEmpty);
    expect(parseCompanions(Uint8List.fromList([1, 2, 3, 4])), isEmpty);
    expect(parseCompanions(Uint8List.sublistView(companionsFile(), 0, 100)), isEmpty, reason: 'a cut record');
  });

  test('reads every kind of key', () {
    final r = parseRemotes(remotesFile())!.single;
    expect((r.name, r.led), ('TV', 'IR LED on GPIO 4'));
    expect(r.keys.map((k) => k.name), ['POWER', 'ODD', 'LIGHT', 'GATE']);
    expect(r.keys[0].code, 'IR NEC, address 0x1F, command 0xA2, 12 bits ABC0, 38 kHz');
    expect(r.keys[1].code, 'IR, an exact copy (2 times), 38 kHz');
    expect(r.keys[1].raw, [900, -450]);
    expect(r.keys[2].code, 'Switch: Press for 0.5 s, GPIO 5 of C4:9E:7E:10:BE:BC');
    expect(
      r.keys[3].code,
      'Radio 433 MHz, RCSWITCH 6, 24 bits 010203, 350 us, gap 10800 us (GPIO 9 of C4:9E:7E:10:BE:BC)',
    );
    expect(r.keys[3].raw, [350]);
  });

  test('a damaged file of remotes is not an empty one', () {
    final all = remotesFile();
    for (final n in [3, 30, all.length - 1]) {
      expect(parseRemotes(Uint8List.sublistView(all, 0, n)), isNull);
    }
    expect(parseRemotes(null), isEmpty);
  });

  test('a backup comes back as it was, and reads one of the web page', () {
    final files = CompanionFiles(companions: companionsFile(), remotes: remotesFile());
    final text = files.toBackup(DateTime(2026, 12, 24));
    final again = CompanionFiles.fromBackup(text);
    expect(again.companions, files.companions);
    expect(again.remotes, files.remotes);
    expect((jsonDecode(text) as Map)['readable'], isNotEmpty);
    expect(CompanionFiles.fromBackup('{"tfn_companion_backup":1,"companions":null,"remotes":"AA=="}').remotes, [0]);
    for (final bad in [
      'x',
      '{}',
      '[]',
      '{"tfn_companion_backup":1,"remotes":"?"}',
      '{"tfn_companion_backup":1,"remotes":5}',
    ]) {
      expect(() => CompanionFiles.fromBackup(bad), throwsA(isA<BoardError>()), reason: bad);
    }
  });
}
