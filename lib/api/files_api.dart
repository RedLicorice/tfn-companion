import 'dart:io';

import 'package:html/parser.dart' as html;

import 'pebble_api.dart';

/// Where a board keeps files: its own storage, or the SD card.
enum Storage {
  board('data', 'Board'),
  card('card', 'SD card');

  const Storage(this.key, this.title);
  final String key;
  final String title;
}

class FileEntry {
  const FileEntry({required this.name, required this.folder, required this.size, this.changed});

  final String name;
  final bool folder;
  final int size;

  /// Null when the board had no clock.
  final DateTime? changed;
}

/// [free] is in bytes, null when the board does not know.
typedef Folder = ({List<FileEntry> entries, int? free});

/// A file to send to the board.
typedef Outgoing = ({String name, int size, Stream<List<int>> Function() read, DateTime? changed});

/// A MIDI song for TILES: [about] is what the board reads in it, or why it cannot play it.
typedef MidiSong = ({String name, String about, bool good});

/// The path of [name] in the folder [path].
String childPath(String path, String name) => path == '/' ? '/$name' : '$path/$name';

/// `/files` (web_files.c), `/del` and `/midi` (wifi_web.c).
extension FilesApi on PebbleApi {
  /// The folders first, then by name. A folder that is not there is a [NoFolder].
  Future<Folder> list(Storage storage, String path) async {
    final Map<String, dynamic> j;
    try {
      j = await getJson('/files', {'op': 'ls', 'root': storage.key, 'path': path});
    } on BoardError catch (e) {
      if (e.message == 'no such folder') throw const NoFolder();
      rethrow;
    }
    final free = j['free'] as int? ?? -1;
    return (
      free: free < 0 ? null : free * 1024,
      entries:
          [
            for (final i in (j['items'] as List? ?? const []).cast<Map<String, dynamic>>())
              FileEntry(
                name: i['n'] as String,
                folder: i['d'] == 1,
                size: i['s'] as int? ?? 0,
                changed: _time(i['t'] as int? ?? 0),
              ),
          ]..sort(
            (a, b) => a.folder == b.folder ? a.name.toLowerCase().compareTo(b.name.toLowerCase()) : (a.folder ? -1 : 1),
          ),
    );
  }

  /// 1980, the first time of the card's file system: anything older is a clock that was not set.
  static DateTime? _time(int seconds) =>
      seconds > 315532800 ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000) : null;

  Future<void> fetchFile(Storage storage, String path, File to, {int? size, Transfer? transfer}) => download(
    '/files',
    to,
    query: {'op': 'get', 'root': storage.key, 'path': path},
    what: path.split('/').last,
    size: size,
    transfer: transfer,
  );

  /// Replaces a file of the same name, once the new one is there whole.
  Future<void> sendFile(Storage storage, String folder, Outgoing file, {Transfer? transfer}) => post(
    '/files',
    query: {
      'op': 'put',
      'root': storage.key,
      'path': childPath(folder, file.name),
      if (file.changed != null) 't': '${file.changed!.millisecondsSinceEpoch ~/ 1000}',
    },
    body: file.read(),
    length: file.size,
    what: file.name,
    transfer: transfer,
  );

  /// Deletes a file of the board's own storage; of a WAV song also its MIDI file.
  Future<void> deleteFile(String path) async {
    // The firmware takes this address as it comes, and answers the same when there is no such file.
    if (Uri.encodeFull(path) != path || path.contains(RegExp('[#?]'))) {
      throw const BoardError('The device cannot delete a file with this name.');
    }
    await command('/del$path');
  }

  static const maxMidi = 256 * 1024;

  /// The board gives the song a safe name of its own, and never replaces another.
  Future<void> sendMidi(Outgoing file, {Transfer? transfer}) {
    if (file.size > maxMidi) throw BoardError('${file.name} is too big: 256 KB at most.');
    return post(
      '/midi',
      query: {'name': file.name},
      body: file.read(),
      length: file.size,
      what: file.name,
      transfer: transfer,
    );
  }

  /// Only the board's page has what it reads in each song.
  Future<List<MidiSong>> midiSongs() async => parseMidiSongs(await getPage('/'));

  static List<MidiSong> parseMidiSongs(String page) => [
    for (final row in html.parse(page).querySelectorAll('div.f'))
      if (row.querySelector('a[href^="/f/midi/"]') case final link?)
        (
          name: link.attributes['href']!.substring('/f/midi/'.length),
          about: row.querySelector('span.s')?.text ?? '',
          good: !(row.querySelector('span.s')?.attributes.containsKey('style') ?? false),
        ),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

class NoFolder extends BoardError {
  const NoFolder() : super('This folder is not there.');
}

/// "1.4 MB"
String sizeText(int bytes) => switch (bytes) {
  < 1024 => '$bytes B',
  < 1024 * 1024 => '${(bytes / 1024).toStringAsFixed(bytes < 10240 ? 1 : 0)} KB',
  < 1024 * 1024 * 1024 => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
  _ => '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB',
};
