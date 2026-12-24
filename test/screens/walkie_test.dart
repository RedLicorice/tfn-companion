import 'dart:async';
import 'dart:typed_data';

import 'package:async/async.dart' show DelegatingStreamSink;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:tfncompanion/audio/audio.dart';
import 'package:tfncompanion/audio/walkie_sound.dart';
import 'package:tfncompanion/screens/walkie_screen.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../api/recorded.dart';
import 'harness.dart';

class FakeSpeaker implements Speaker {
  bool broken = false;
  final List<String> log = [];
  @override
  Future<void> start() async => broken ? throw const FormatException() : log.add('start');
  @override
  void play(Uint8List pcm) => log.add('play ${pcm.length}');
  @override
  Future<void> stop() async => log.add('stop');
}

class FakeMicrophone implements Microphone {
  bool allow = true;

  /// When set, the microphone starts only when this completes.
  Completer<void>? gate;
  StreamController<Uint8List>? sound;
  final List<String> log = [];
  @override
  Future<bool> allowed() async => allow;
  @override
  Future<Stream<Uint8List>> start() async {
    await gate?.future;
    log.add('start');
    return (sound = StreamController<Uint8List>()).stream;
  }

  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> dispose() async => log.add('dispose');
}

class FakeSocket extends StreamChannelMixin<Object?> implements WebSocketChannel {
  final incoming = StreamController<Object?>();
  final outgoing = StreamController<Object?>();
  late final List<Object?> sent = [];

  FakeSocket() {
    outgoing.stream.listen(sent.add);
  }

  @override
  Future<void> get ready async {}
  @override
  Stream<Object?> get stream => incoming.stream;
  @override
  WebSocketSink get sink => _Sink(outgoing.sink);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
}

class _Sink extends DelegatingStreamSink<Object?> implements WebSocketSink {
  _Sink(super.sink);
  @override
  Future<void> close([int? closeCode, String? closeReason]) => super.close();
}

void main() {
  const closed = '{"open":false,"paired":false,"peer":"","talk":"none","hear_them":0,"they_hear_me":0}';
  const paired = '{"open":true,"paired":true,"peer":"KITCHEN","talk":"the other board","hear_them":1,"they_hear_me":0}';
  const friends =
      '{"name":"G-OS TEST","mac":"020000000001","max":16,"friends":[{"name":"KITCHEN","mac":"020000000002","near":true}]}';

  late FakeSpeaker speaker;
  late FakeMicrophone microphone;
  late List<FakeSocket> sockets;
  late List<(Uri, Map<String, String>)> opened;

  Future<Harness> open(WidgetTester tester, {String talkie = closed}) async {
    final h = Harness(tester);
    speaker = FakeSpeaker();
    microphone = FakeMicrophone();
    sockets = [];
    opened = [];
    h.board.routes['/api/walkie'] = (_) => json(talkie);
    h.board.routes['/api/friends'] = (r) =>
        json(r.url.queryParameters.containsKey('rm') ? friends.replaceFirst(RegExp(r'\[.*\]'), '[]') : friends);
    await h.show(
      const WalkieScreen(boardId),
      overrides: [
        speakerProvider.overrideWithValue(speaker),
        microphoneProvider.overrideWithValue(microphone),
        soundSocketProvider.overrideWithValue((uri, headers) {
          opened.add((uri, headers));
          return (sockets..add(FakeSocket())).last;
        }),
      ],
    );
    return h;
  }

  final packet = Int16List.fromList(List.filled(400, 8000)).buffer.asUint8List();

  testWidgets('shows TALKIE and the friends, sets a switch, removes a friend', (tester) async {
    final h = await open(tester, talkie: paired);
    expect(find.text('TALKIE with KITCHEN'), findsOneWidget);
    await h.tap(find.text('They hear me'));
    expect(h.asked('/api/walkie').last.url.queryParameters, {'set': 'they_hear_me', 'on': '1'});
    expect(tester.widgetList<Switch>(find.byType(Switch)).map((s) => s.value), [true, true]);
    await h.tap(find.byTooltip('Remove'));
    await h.tap(find.text('Remove'));
    expect(h.asked('/api/friends').last.url.queryParameters, {'rm': '020000000002'});
    expect(find.text('KITCHEN'), findsNothing);
  });

  testWidgets('listens: the sound plays, and the first of it reads TALKIE again', (tester) async {
    final h = await open(tester);
    await h.tap(find.text('Listen'));
    expect(opened.single.$1.toString(), 'ws://192.0.2.10/ws/audio');
    expect(sockets.single.sent, ['listen 1']);
    final before = h.asked('/api/walkie').length;
    sockets.single.incoming
      ..add(packet)
      ..add(packet);
    await h.settle();
    expect(speaker.log, ['start', 'play 800', 'play 800']);
    expect(h.asked('/api/walkie').length, before + 1);
    await h.tap(find.text('Listening'));
    expect(sockets.single.sent.last, 'listen 0');
    sockets.single.incoming.add(packet);
    await h.settle();
    expect(speaker.log, hasLength(3), reason: 'a late packet is not played');
  });

  testWidgets('holds to talk, half duplex', (tester) async {
    final h = await open(tester);
    await h.tap(find.text('Listen'));
    final finger = await tester.startGesture(tester.getCenter(find.text('Hold to talk')));
    await h.settle();
    expect(find.text('Talking'), findsOneWidget);
    microphone.sound!.add(packet);
    sockets.single.incoming.add(packet);
    await h.settle();
    expect(sockets.single.sent.last, packet);
    expect(speaker.log, ['start']);
    await finger.up();
    await h.settle();
    expect(microphone.log, ['start', 'stop']);
    expect(find.text('Hold to talk'), findsOneWidget);
  });

  testWidgets('a finger that left before the microphone started leaves it off', (tester) async {
    final h = await open(tester);
    microphone.gate = Completer();
    final finger = await tester.startGesture(tester.getCenter(find.text('Hold to talk')));
    await h.settle();
    await finger.up();
    microphone.gate!.complete();
    await h.settle();
    expect(microphone.log, ['start', 'stop']);
    expect(find.text('Hold to talk'), findsOneWidget);
  });

  testWidgets('says why it cannot talk, and when the sound ends', (tester) async {
    final h = await open(tester);
    microphone.allow = false;
    await h.tap(find.text('Hold to talk'));
    expect(find.textContaining('Allow the microphone'), findsOneWidget);
    await h.tap(find.text('Listen'));
    unawaited(sockets.single.incoming.close());
    await h.settle();
    expect(find.text('Listen'), findsOneWidget);
    expect(find.text('The sound link ended.'), findsOneWidget);
    expect(speaker.log.last, 'stop');
    await h.tap(find.text('Listen'));
    expect(sockets, hasLength(2));
  });

  testWidgets('a speaker that does not start gives the connection back', (tester) async {
    final h = await open(tester);
    speaker.broken = true;
    await h.tap(find.text('Listen'));
    expect(sockets.single.outgoing.isClosed, isTrue);
    expect(find.text('The device did not open its sound.'), findsOneWidget);
    speaker.broken = false;
    await h.tap(find.text('Listen'));
    expect(find.text('Listening'), findsOneWidget);
  });

  testWidgets('leaving ends the sound', (tester) async {
    final h = await open(tester);
    await h.tap(find.text('Listen'));
    await tester.pumpWidget(const SizedBox());
    await h.settle();
    expect(speaker.log.last, 'stop');
    expect(microphone.log, ['dispose']);
    expect(sockets.single.outgoing.isClosed, isTrue);
  });
}
