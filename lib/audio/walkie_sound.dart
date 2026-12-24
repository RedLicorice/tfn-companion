import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../api/pebble_api.dart';
import '../api/walkie_api.dart';
import '../devices/devices.dart';
import 'audio.dart';

/// Opens the sound socket of a board (a fake in the tests).
final soundSocketProvider = Provider<WebSocketChannel Function(Uri uri, Map<String, String> headers)>(
  (ref) =>
      (uri, headers) => IOWebSocketChannel.connect(uri, headers: headers, connectTimeout: bluetoothTimeout),
);

/// [heard]: the board's sound arrives. [error] is why the last sound ended, null when nothing went wrong.
typedef WalkieSoundState = ({bool listening, bool heard, bool talking, PebbleException? error});

final walkieSoundProvider = NotifierProvider.autoDispose.family<WalkieSound, WalkieSoundState, String>(WalkieSound.new);

/// The sound between the iPhone and a board, for as long as its screen is open.
class WalkieSound extends Notifier<WalkieSoundState> {
  WalkieSound(this.id);
  final String id;

  /// How loud the board is now, 0 to 1.
  final level = ValueNotifier<double>(0);

  Future<WebSocketChannel>? _socket;
  StreamSubscription<Uint8List>? _mic;

  /// The finger is on the button: the microphone takes a moment to start, and the finger may be gone by then.
  bool _held = false;

  @override
  WalkieSoundState build() {
    // Read here: a provider cannot be read while this one goes away.
    final speaker = ref.watch(speakerProvider);
    final microphone = ref.watch(microphoneProvider);
    ref.onDispose(() {
      _held = false;
      unawaited(_mic?.cancel());
      unawaited(microphone.dispose());
      unawaited(speaker.stop());
      unawaited(_socket?.then((s) => s.sink.close(), onError: (_) {}));
      level.dispose();
    });
    return (listening: false, heard: false, talking: false, error: null);
  }

  void _set({bool? listening, bool? heard, bool? talking, PebbleException? error}) {
    if (!ref.mounted) return;
    final on = listening ?? state.listening;
    state = (listening: on, heard: on && (heard ?? state.heard), talking: talking ?? state.talking, error: error);
    if (!state.listening) level.value = 0;
  }

  Future<WebSocketChannel> _connected() => _socket ??= _connect();

  Future<WebSocketChannel> _connect() async {
    WebSocketChannel? socket;
    try {
      final api = (await ref.read(routeProvider(id).future)).api;
      final open = ref.read(soundSocketProvider);
      final speaker = ref.read(speakerProvider);
      socket = open(api.audioSocket, api.authorization);
      await socket.ready;
      await speaker.start();
      if (!ref.mounted) {
        await speaker.stop();
        throw const Unreachable();
      }
      socket.stream.listen(_hear, onDone: _lost, onError: (_) => _lost(), cancelOnError: true);
      return socket;
    } on PebbleException {
      _drop(socket);
      rethrow;
    } on Exception {
      _drop(socket);
      throw const Unreachable('The device did not open its sound.');
    }
  }

  /// The board has few connections: one that failed must not keep its place.
  void _drop(WebSocketChannel? socket) {
    _socket = null;
    unawaited(socket?.sink.close().catchError((_) {}));
  }

  void _hear(Object? message) {
    // Not while the iPhone talks: its microphone would send the device its own sound back.
    if (message is! List<int> || !state.listening || state.talking || !ref.mounted) return;
    final pcm = message is Uint8List ? message : Uint8List.fromList(message);
    ref.read(speakerProvider).play(pcm);
    level.value = loudness(pcm);
    if (!state.heard) _set(heard: true);
  }

  void _lost() {
    _socket = null;
    if (!ref.mounted) return;
    final busy = state.listening || state.talking;
    unawaited(_quiet());
    unawaited(ref.read(speakerProvider).stop());
    _set(listening: false, talking: false, error: busy ? const Unreachable('The sound link ended.') : null);
  }

  Future<void> listen(bool on) async {
    try {
      final socket = await _connected();
      socket.sink.add(on ? 'listen 1' : 'listen 0');
      _set(listening: on);
    } on PebbleException catch (e) {
      _set(listening: false, error: e);
    }
  }

  Future<void> talk(bool on) async {
    _held = on;
    if (!on) {
      await _quiet();
      _set(talking: false);
      return;
    }
    final microphone = ref.read(microphoneProvider);
    try {
      if (!await microphone.allowed()) {
        throw const BoardError('Allow the microphone for G-OS in the iOS Settings.');
      }
      final socket = await _connected();
      if (!_held || !ref.mounted || _mic != null) return;
      final sound = await microphone.start();
      _mic = sound.listen(socket.sink.add);
      if (_held && ref.mounted) {
        _set(talking: true);
      } else {
        await _quiet();
      }
    } on PebbleException catch (e) {
      _set(talking: false, error: e);
    } on Exception {
      _set(talking: false, error: const BoardError('The microphone did not start.'));
    }
  }

  Future<void> _quiet() async {
    final mic = _mic;
    if (mic == null) return;
    _mic = null;
    final microphone = ref.mounted ? ref.read(microphoneProvider) : null;
    await mic.cancel();
    await microphone?.stop();
  }
}
