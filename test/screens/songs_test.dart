import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:tfncompanion/audio/audio.dart';
import 'package:tfncompanion/screens/midi_screen.dart';
import 'package:tfncompanion/screens/songs_screen.dart';

import '../api/recorded.dart';
import 'harness.dart';

class FakePlayer implements SongPlayer {
  final List<String> log = [];
  void Function()? onEnd;
  bool broken = false;

  @override
  Future<Duration> play(File song, {required void Function() onEnd}) async {
    if (broken) throw const FormatException();
    log.add('play ${song.readAsStringSync()}');
    this.onEnd = onEnd;
    return const Duration(seconds: 90);
  }

  @override
  Duration position = const Duration(seconds: 5);
  @override
  void seek(Duration to) => log.add('seek ${to.inSeconds}');
  @override
  void setPaused(bool paused) => log.add(paused ? 'pause' : 'resume');
  @override
  Future<void> stop() async => log.add('stop');
}

void main() {
  const exports =
      '{"ok":true,"root":"data","free":100,"path":"/exports","items":[{"n":"beat.wav","d":0,"s":4,"t":1797890000},'
      '{"n":"beat.mid","d":0,"s":2,"t":1797890000},{"n":"alone.mid","d":0,"s":2,"t":1797890000}]}';

  late FakePlayer player;
  Future<Harness> open(WidgetTester tester) async {
    final h = Harness(tester);
    player = FakePlayer();
    h.board.routes['/files'] = (r) => switch (r.url.queryParameters) {
      {'op': 'get', 'path': final p} => http.Response('data of $p', 200),
      {'path': '/exports'} => json(exports),
      _ => json('{"ok":false,"msg":"no such folder"}'),
    };
    h.board.routes['/del/exports/beat.wav'] = done;
    await h.show(const SongsScreen(boardId), overrides: [songPlayerProvider.overrideWithValue(player)]);
    return h;
  }

  Future<void> choose(Harness h, String song, String what) async {
    await h.tap(find.descendant(of: find.widgetWithText(ListTile, song), matching: find.byIcon(Icons.more_vert)));
    await h.tap(find.text(what));
  }

  testWidgets('a song goes with its MIDI file; no samples folder is no error', (tester) async {
    await open(tester);
    expect(find.text('beat.wav'), findsOneWidget);
    expect(find.text('beat.mid'), findsNothing);
    expect(find.text('alone.mid'), findsOneWidget);
    expect(find.text('None yet.'), findsOneWidget);
  });

  testWidgets('plays, pauses and ends; the song is fetched once', (tester) async {
    final h = await open(tester);
    await h.tap(find.text('beat.wav'));
    expect(player.log, ['play data of /exports/beat.wav']);
    expect(find.text('0:05 / 1:30'), findsOneWidget);
    await h.tap(find.byTooltip('Pause'));
    await h.tap(find.byTooltip('Play'));
    expect(player.log.skip(1), ['pause', 'resume']);
    player.onEnd!();
    await h.settle();
    expect(find.byTooltip('Pause'), findsNothing);
    await h.tap(find.text('beat.wav'));
    expect(h.board.requests.where((r) => r.url.queryParameters['op'] == 'get'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
    expect(player.log.last, 'stop');
  });

  testWidgets('a song that cannot play leaves no player behind', (tester) async {
    final h = await open(tester);
    await h.tap(find.text('beat.wav'));
    expect(find.byTooltip('Pause'), findsOneWidget);
    player.broken = true;
    h.board.routes['/files'] = (r) => r.url.queryParameters['op'] == 'get'
        ? http.Response('x', 200)
        : json(exports.replaceFirst('alone.mid', 'other.wav'));
    await tester.fling(find.text('alone.mid'), const Offset(0, 400), 1000);
    await h.settle();
    await h.tap(find.text('other.wav').first);
    expect(find.textContaining('cannot play this file'), findsOneWidget);
    expect(find.byTooltip('Pause'), findsNothing);
  });

  testWidgets('saves the WAV, an MP3 and the MIDI', (tester) async {
    final h = await open(tester);
    await choose(h, 'beat.wav', 'Save the WAV');
    await choose(h, 'beat.wav', 'Save as MP3');
    await choose(h, 'beat.wav', 'Save the MIDI');
    expect(h.shared, [
      ('beat.wav', 'data of /exports/beat.wav'),
      ('beat.mp3', 'mp3 of data of /exports/beat.wav'),
      ('beat.mid', 'data of /exports/beat.mid'),
    ]);
    h.link.failWith = 'mp3';
    await choose(h, 'beat.wav', 'Save as MP3');
    expect(h.shared.last.$1, 'beat.mp3', reason: 'made before');
  });

  testWidgets('deletes after a question', (tester) async {
    final h = await open(tester);
    await choose(h, 'beat.wav', 'Delete');
    await h.tap(find.text('Cancel'));
    expect(h.asked('/del/exports/beat.wav'), isEmpty);
    await choose(h, 'beat.wav', 'Delete');
    await h.tap(find.widgetWithText(FilledButton, 'Delete'));
    expect(h.asked('/del/exports/beat.wav'), hasLength(1));
  });

  testWidgets('MIDI songs: what the device reads in them, upload, limits', (tester) async {
    final h = Harness(tester);
    h.board.routes['/'] = (_) => json(midiRows);
    h.board.routes['/midi'] = (r) => r.url.queryParameters['name'] == 'no.mid'
        ? http.Response('This is not a MIDI file.', 400)
        : http.Response('ok', 200);
    await h.show(const MidiScreen(boardId));
    expect(find.text('3 channels, 1:20'), findsOneWidget);
    expect(find.text('no notes'), findsOneWidget);
    expect(find.text('tune.wav'), findsNothing);

    h.picked = [
      outgoing('my song.mid', [1, 2]),
    ];
    await h.tap(find.byTooltip('Upload songs'));
    expect(h.askedType, 'public.midi-audio');
    expect(h.asked('/midi').single.url.query, 'name=my%20song.mid');
    expect(h.asked('/midi').single.bodyBytes, [1, 2]);

    h.picked = [
      outgoing('no.mid', [1]),
    ];
    await h.tap(find.byTooltip('Upload songs'));
    expect(find.text('This is not a MIDI file.'), findsOneWidget);

    h.picked = [outgoing('big.mid', List.filled(256 * 1024 + 1, 0))];
    await h.tap(find.byTooltip('Upload songs'));
    expect(find.textContaining('256 KB at most'), findsOneWidget);
    expect(h.asked('/midi'), hasLength(2));
  });
}
