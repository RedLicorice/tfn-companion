import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_session/audio_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:record/record.dart';

/// The sound of the walkie: 16-bit mono PCM at this rate, in packets of this many bytes (web_walkie.c PKT_N).
const walkieRate = 8000;
const walkiePacket = 800;

/// Plays what a board hears. [start] comes first.
abstract interface class Speaker {
  Future<void> start();
  void play(Uint8List pcm);
  Future<void> stop();
}

/// The microphone of the iPhone as [walkiePacket]s.
abstract interface class Microphone {
  /// False when the user does not allow it.
  Future<bool> allowed();
  Future<Stream<Uint8List>> start();
  Future<void> stop();
  Future<void> dispose();
}

/// Plays one song file at a time.
abstract interface class SongPlayer {
  /// [onEnd] is called when the song ends by itself.
  Future<Duration> play(File song, {required void Function() onEnd});
  void setPaused(bool paused);
  void seek(Duration to);
  Duration get position;
  Future<void> stop();
}

/// One for each walkie screen.
final speakerProvider = Provider.autoDispose<Speaker>((ref) => _SoLoudSpeaker());
final microphoneProvider = Provider.autoDispose<Microphone>((ref) => _RecordMicrophone());
final songPlayerProvider = Provider<SongPlayer>((ref) => _SoLoudSongPlayer());

/// The app's sounds mix with other apps, like the silence of "Stay live" does, so neither stops the other.
Future<void> _session(AVAudioSessionCategory category, [AVAudioSessionCategoryOptions? more]) async {
  const mix = AVAudioSessionCategoryOptions.mixWithOthers;
  final session = await AudioSession.instance;
  await session.configure(
    AudioSessionConfiguration(
      avAudioSessionCategory: category,
      avAudioSessionCategoryOptions: more == null ? mix : mix | more,
    ),
  );
  await session.setActive(true);
}

class _SoLoudSpeaker implements Speaker {
  final _engine = SoLoud.instance;
  AudioSource? _source;
  var _played = Duration.zero;

  /// How much sound waits before it plays, so that a late packet makes no gap.
  static const _lead = 0.15;

  /// Bluetooth can hold packets back and then bring them all at once: more than this is skipped, or the board would be
  /// heard later and later.
  static const _most = Duration(seconds: 1);

  @override
  Future<void> start() async {
    // Also for the microphone, so that talking does not change the session.
    await _session(
      AVAudioSessionCategory.playAndRecord,
      AVAudioSessionCategoryOptions.defaultToSpeaker | AVAudioSessionCategoryOptions.allowBluetooth,
    );
    await _engine.init();
    _played = Duration.zero;
    final source = _source = _engine.setBufferStream(
      maxBufferSizeDuration: const Duration(seconds: 30),
      bufferingType: BufferingType.released,
      bufferingTimeNeeds: _lead,
      sampleRate: walkieRate,
      channels: Channels.mono,
      format: BufferType.s16le,
    );
    _engine.play(source);
  }

  @override
  void play(Uint8List pcm) {
    final source = _source;
    if (source == null || _played - _engine.getStreamTimeConsumed(source) > _most) return;
    _engine.addAudioDataStream(source, pcm);
    _played += Duration(microseconds: pcm.length ~/ 2 * 1000000 ~/ walkieRate);
  }

  @override
  Future<void> stop() async {
    if (_source == null) return;
    _source = null;
    _engine.deinit();
  }
}

class _RecordMicrophone implements Microphone {
  final _recorder = AudioRecorder();

  @override
  Future<bool> allowed() => _recorder.hasPermission();

  @override
  Future<Stream<Uint8List>> start() async {
    final sound = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        // A multiple of the walkie's rate that is also good for the speaker, which shares the session.
        sampleRate: walkieRate * 3,
        numChannels: 1,
        iosConfig: IosRecordConfig(
          categoryOptions: [
            IosAudioCategoryOption.mixWithOthers,
            IosAudioCategoryOption.defaultToSpeaker,
            IosAudioCategoryOption.allowBluetooth,
          ],
        ),
      ),
    );
    return sound.transform(walkiePackets(3));
  }

  @override
  Future<void> stop() => _recorder.stop();

  @override
  Future<void> dispose() => _recorder.dispose();
}

/// Cuts 16-bit PCM of any chunk size into packets at a rate [divide] times lower: each sample is the mean of the ones
/// it replaces, as the board does with its own microphone.
StreamTransformer<Uint8List, Uint8List> walkiePackets(int divide) {
  final rest = BytesBuilder();
  final need = walkiePacket * divide;
  return StreamTransformer.fromHandlers(
    handleData: (chunk, out) {
      rest.add(chunk);
      if (rest.length < need) return;
      final all = rest.takeBytes();
      var at = 0;
      for (; all.length - at >= need; at += need) {
        final from = ByteData.sublistView(all, at, at + need);
        final to = ByteData(walkiePacket);
        for (var i = 0; i < walkiePacket ~/ 2; i++) {
          var sum = 0;
          for (var k = 0; k < divide; k++) {
            sum += from.getInt16((i * divide + k) * 2, Endian.little);
          }
          to.setInt16(i * 2, (sum / divide).round(), Endian.little);
        }
        out.add(to.buffer.asUint8List());
      }
      rest.add(Uint8List.sublistView(all, at));
    },
  );
}

/// The loudest sample of 16-bit PCM, 0 to 1.
double loudness(Uint8List pcm) {
  final b = ByteData.sublistView(pcm);
  var most = 0;
  for (var i = 0; i + 1 < pcm.length; i += 2) {
    final v = b.getInt16(i, Endian.little).abs();
    if (v > most) most = v;
  }
  return most / 32768;
}

class _SoLoudSongPlayer implements SongPlayer {
  final _engine = SoLoud.instance;
  SoundHandle? _handle;

  @override
  Future<Duration> play(File song, {required void Function() onEnd}) async {
    await stop();
    await _session(AVAudioSessionCategory.playback);
    await _engine.init();
    final source = await _engine.loadFile(song.path, mode: LoadMode.disk);
    final handle = _handle = _engine.play(source);
    unawaited(
      source.allInstancesFinished.first.then((_) {
        if (_handle == handle) onEnd();
      }, onError: (_) {}),
    );
    return _engine.getLength(source);
  }

  @override
  void setPaused(bool paused) {
    if (_handle case final h?) _engine.setPause(h, paused);
  }

  @override
  void seek(Duration to) {
    if (_handle case final h?) _engine.seek(h, to);
  }

  @override
  Duration get position => switch (_handle) {
    final h? when _engine.getIsValidVoiceHandle(h) => _engine.getPosition(h),
    _ => Duration.zero,
  };

  @override
  Future<void> stop() async {
    _handle = null;
    // Also after a song that did not load.
    if (_engine.isInitialized) _engine.deinit();
  }
}
