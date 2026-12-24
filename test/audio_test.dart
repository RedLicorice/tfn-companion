import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tfncompanion/audio/audio.dart';

void main() {
  test('cuts any chunks into packets of the walkie, each sample the mean of three', () async {
    const packets = 2;
    final samples = Int16List(400 * 3 * packets + 10);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = (i ~/ 3) - 400 + (i % 3) - 1;
    }
    final bytes = samples.buffer.asUint8List();
    // Odd sizes: a chunk may end in the middle of a sample.
    final chunks = [
      for (var i = 0; i < bytes.length; i += 777) Uint8List.sublistView(bytes, i, (i + 777).clamp(0, bytes.length)),
    ];
    final out = await Stream.fromIterable(chunks).transform(walkiePackets(3)).toList();
    expect(out.map((p) => p.length), [walkiePacket, walkiePacket]);
    final got = [for (final p in out) ...Int16List.sublistView(p)];
    expect(got, [for (var i = 0; i < 800; i++) i - 400]);
  });

  test('loudness', () {
    expect(loudness(Uint8List(0)), 0);
    expect(loudness(Int16List.fromList([100, -16384, 5]).buffer.asUint8List()), 0.5);
  });
}
