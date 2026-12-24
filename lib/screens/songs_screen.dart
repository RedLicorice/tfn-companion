import 'dart:async';
import 'dart:io';

import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/files_api.dart';
import '../api/pebble_api.dart';
import '../audio/audio.dart';
import '../devices/devices.dart';
import '../link/link_provider.dart';
import 'common.dart';
import 'transfer.dart';

/// A file of the board's exports: [midi] is the path of the MIDI file of a WAV song that has one.
typedef Song = ({String path, FileEntry file, String? midi});
typedef Songs = ({List<Song> songs, List<Song> samples, int? free});

bool isWav(String name) => name.toLowerCase().endsWith('.wav');

String _stem(String name) => name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;

/// The files of [folder] as songs: a MIDI file goes with the WAV of its name.
List<Song> pairSongs(String folder, List<FileEntry> entries) {
  final files = entries.where((e) => !e.folder).toList();
  final wavs = {
    for (final f in files)
      if (isWav(f.name)) _stem(f.name),
  };
  final midis = {
    for (final f in files)
      if (f.name.toLowerCase().endsWith('.mid')) _stem(f.name): f.name,
  };
  return [
    for (final f in files)
      if (isWav(f.name) || !(midis[_stem(f.name)] == f.name && wavs.contains(_stem(f.name))))
        (
          path: childPath(folder, f.name),
          file: f,
          midi: isWav(f.name) && midis.containsKey(_stem(f.name)) ? childPath(folder, midis[_stem(f.name)]!) : null,
        ),
  ];
}

final songsProvider = FutureProvider.autoDispose.family<Songs, String>((ref, id) async {
  final api = (await ref.watch(routeProvider(id).future)).api;
  Future<Folder> list(String path) async {
    try {
      return await api.list(Storage.board, path);
    } on NoFolder {
      return (entries: <FileEntry>[], free: null);
    }
  }

  final songs = await list('/exports');
  final samples = await list('/samples');
  return (
    songs: pairSongs('/exports', songs.entries),
    samples: pairSongs('/samples', samples.entries),
    free: songs.free ?? samples.free,
  );
});

enum _Do { wav, mp3, midi, delete }

/// The songs that PADS, DRUMS and STUDIO exported, and the voice samples: play, save as WAV, MP3 or MIDI, delete.
class SongsScreen extends ConsumerStatefulWidget {
  const SongsScreen(this.deviceId, {super.key});
  final String deviceId;

  @override
  ConsumerState<SongsScreen> createState() => _SongsScreenState();
}

class _SongsScreenState extends ConsumerState<SongsScreen> {
  late final SongPlayer _player;
  late final DeviceCall _call;

  /// The songs that are already here, until the screen closes.
  final Map<String, File> _here = {};
  Future<Directory>? _folder;
  ({Song song, Duration length, bool paused})? _playing;

  Future<Directory> get _scratch => _folder ??= ref.read(scratchProvider)();

  @override
  void initState() {
    super.initState();
    _player = ref.read(songPlayerProvider);
    _call = ref.read(callProvider(widget.deviceId));
  }

  @override
  void dispose() {
    unawaited(_player.stop());
    unawaited(_folder?.then((d) => d.delete(recursive: true)));
    super.dispose();
  }

  /// The song as a file of the iPhone.
  Future<File?> _get(Song song) async {
    // A song that was exported again under its name is another one.
    final key = '${song.path} ${song.file.size} ${song.file.changed}';
    if (_here[key] case final file?) return file;
    final folder = await (await _scratch).createTemp();
    if (!mounted) return null;
    return withProgress(context, (t) async {
      final to = File('${folder.path}/${safeName(song.file.name)}');
      await _call((api) => api.fetchFile(Storage.board, song.path, to, size: song.file.size, transfer: t));
      return _here[key] = to;
    });
  }

  Future<void> _play(Song song) async {
    final now = _playing;
    if (now != null && now.song.path == song.path) {
      _player.setPaused(!now.paused);
      setState(() => _playing = (song: now.song, length: now.length, paused: !now.paused));
      return;
    }
    final file = await _get(song);
    if (file == null || !mounted) return;
    try {
      final length = await _player.play(
        file,
        onEnd: () {
          if (mounted) setState(() => _playing = null);
        },
      );
      if (mounted) setState(() => _playing = (song: song, length: length, paused: false));
    } on Exception {
      // The song before this one has stopped too.
      if (mounted) setState(() => _playing = null);
      if (mounted) showError(context, const BoardError('The iPhone cannot play this file.'));
    }
  }

  Future<void> _mp3(Song song) async {
    final wav = await _get(song);
    if (wav == null || !mounted) return;
    final share = ref.read(shareProvider);
    final link = ref.read(linkHostApiProvider);
    final mp3 = File('${wav.parent.path}/${_stem(wav.uri.pathSegments.last)}.mp3');
    final made = await withProgress(context, (_) async {
      try {
        if (!mp3.existsSync()) await link.wavToMp3(wav.path, mp3.path);
        return true;
      } on PlatformException {
        throw const BoardError('This song cannot become an MP3. Save the WAV.');
      }
    }, canCancel: false);
    if (made != null) await share(mp3);
  }

  Future<void> _delete(Song song) async {
    if (!await confirm(context, 'Delete ${song.file.name} from the device?', 'Delete') || !mounted) return;
    if (_playing?.song.path == song.path) {
      await _player.stop();
      if (!mounted) return;
      setState(() => _playing = null);
    }
    await attempt(context, () => _call((api) => api.deleteFile(song.path)));
    if (mounted) ref.invalidate(songsProvider(widget.deviceId));
  }

  Future<void> _menu(Song song, _Do what) async {
    switch (what) {
      case _Do.wav:
        final file = await _get(song);
        if (file != null && mounted) await ref.read(shareProvider)(file);
      case _Do.mp3:
        await _mp3(song);
      case _Do.midi:
        await fetchAndShare(
          context,
          ref,
          song.midi!.split('/').last,
          (to, t) => _call((api) => api.fetchFile(Storage.board, song.midi!, to, transfer: t)),
        );
      case _Do.delete:
        await _delete(song);
    }
  }

  Widget _row(Song song) {
    final wav = isWav(song.file.name);
    final on = _playing?.song.path == song.path;
    return ListTile(
      key: ValueKey(song.path),
      selected: on,
      leading: Icon(
        !wav
            ? Icons.insert_drive_file_outlined
            : on && !_playing!.paused
            ? Icons.pause_circle
            : Icons.play_circle,
        size: 32,
      ),
      title: Text(song.file.name),
      subtitle: Text(sizeText(song.file.size)),
      onTap: wav ? () => _play(song) : () => _menu(song, _Do.wav),
      trailing: PopupMenuButton<_Do>(
        onSelected: (d) => _menu(song, d),
        itemBuilder: (_) => [
          PopupMenuItem(value: _Do.wav, child: Text(wav ? 'Save the WAV' : 'Save')),
          if (wav) const PopupMenuItem(value: _Do.mp3, child: Text('Save as MP3')),
          if (song.midi != null) const PopupMenuItem(value: _Do.midi, child: Text('Save the MIDI')),
          const PopupMenuItem(value: _Do.delete, child: Text('Delete')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DataScreen(
    title: 'Songs',
    deviceId: widget.deviceId,
    data: songsProvider(widget.deviceId),
    bottom: _playing == null
        ? null
        : _PlayerBar(
            player: _player,
            name: _playing!.song.file.name,
            length: _playing!.length,
            paused: _playing!.paused,
            onPause: () => _play(_playing!.song),
          ),
    builder: (all) => [
      const Heading('Songs'),
      if (all.songs.isEmpty) const Note('Export a song in PADS, DRUMS or STUDIO and it comes here.'),
      ...all.songs.map(_row),
      const Heading('Voice samples'),
      if (all.samples.isEmpty) const Note('None yet.'),
      ...all.samples.map(_row),
      if (all.free case final free?) Note('${sizeText(free)} free on the device'),
    ],
  );
}

class _PlayerBar extends StatefulWidget {
  const _PlayerBar({
    required this.player,
    required this.name,
    required this.length,
    required this.paused,
    required this.onPause,
  });

  final SongPlayer player;
  final String name;
  final Duration length;
  final bool paused;
  final VoidCallback onPause;

  @override
  State<_PlayerBar> createState() => _PlayerBarState();
}

class _PlayerBarState extends State<_PlayerBar> with SingleTickerProviderStateMixin {
  /// The bar moves with the frames of the screen, as every animation; it rests while the song is paused.
  late final Ticker _ticker = createTicker((_) => _at.value = widget.player.position);
  final _at = ValueNotifier(Duration.zero);
  double? _dragged;

  @override
  void initState() {
    super.initState();
    if (!widget.paused) unawaited(_ticker.start());
  }

  @override
  void didUpdateWidget(_PlayerBar old) {
    super.didUpdateWidget(old);
    if (widget.paused) {
      _ticker.stop();
    } else if (!_ticker.isActive) {
      unawaited(_ticker.start());
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _at.dispose();
    super.dispose();
  }

  static String _clock(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final length = widget.length.inMilliseconds.toDouble();
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
          child: Row(
            children: [
              IconButton(
                tooltip: widget.paused ? 'Play' : 'Pause',
                icon: Icon(widget.paused ? Icons.play_arrow : Icons.pause),
                onPressed: widget.onPause,
              ),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: _at,
                  builder: (context, at, _) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(widget.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Slider(
                        max: length,
                        value: (_dragged ?? at.inMilliseconds.toDouble()).clamp(0, length),
                        onChanged: (v) => setState(() => _dragged = v),
                        onChangeEnd: (v) {
                          final to = Duration(milliseconds: v.round());
                          widget.player.seek(to);
                          _at.value = to;
                          setState(() => _dragged = null);
                        },
                      ),
                    ],
                  ),
                ),
              ),
              ValueListenableBuilder(
                valueListenable: _at,
                builder: (context, at, _) => Text(
                  '${_clock(at)} / ${_clock(widget.length)}',
                  style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
