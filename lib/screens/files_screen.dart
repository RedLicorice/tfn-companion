import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/files_api.dart';
import '../devices/devices.dart';
import 'common.dart';
import 'transfer.dart';

typedef FolderKey = ({String device, Storage storage, String path});

final folderProvider = FutureProvider.autoDispose.family<Folder, FolderKey>(
  (ref, k) async => (await ref.watch(routeProvider(k.device).future)).api.list(k.storage, k.path),
);

/// The files of a device: its own storage and its SD card.
class FilesScreen extends ConsumerStatefulWidget {
  const FilesScreen(this.deviceId, {this.storage = Storage.board, this.path = '/', super.key});

  final String deviceId;
  final Storage storage;
  final String path;

  @override
  ConsumerState<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends ConsumerState<FilesScreen> {
  late Storage _storage = widget.storage;

  FolderKey get _key => (device: widget.deviceId, storage: _storage, path: widget.path);

  Future<void> _upload() async {
    final here = ref.read(folderProvider(_key)).value;
    if (here == null) return;
    final files = await ref.read(pickFilesProvider)();
    if (files.isEmpty || !mounted) return;
    // Both storages are FAT: "SONG.WAV" and "song.wav" are one file.
    final names = {for (final e in here.entries) e.name.toLowerCase()};
    final old = [
      for (final f in files)
        if (names.contains(f.name.toLowerCase())) f.name,
    ];
    if (old.isNotEmpty && !await confirm(context, 'Replace ${old.join(', ')}?', 'Replace')) return;
    if (!mounted) return;
    final key = _key;
    final call = ref.read(callProvider(widget.deviceId));
    await withProgress(context, (t) async {
      for (final f in files) {
        await call((api) => api.sendFile(key.storage, key.path, f, transfer: t));
      }
    });
    if (mounted) ref.invalidate(folderProvider(key));
  }

  void _open(FileEntry e) {
    final path = childPath(widget.path, e.name);
    if (e.folder) {
      Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => FilesScreen(widget.deviceId, storage: _storage, path: path),
        ),
      );
    } else {
      final storage = _storage;
      final call = ref.read(callProvider(widget.deviceId));
      fetchAndShare(
        context,
        ref,
        e.name,
        (to, t) => call((api) => api.fetchFile(storage, path, to, size: e.size, transfer: t)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final root = widget.path == '/';
    return DataScreen(
      title: root ? 'Files' : widget.path.split('/').last,
      deviceId: widget.deviceId,
      data: folderProvider(_key),
      actions: [IconButton(tooltip: 'Upload here', icon: const Icon(Icons.upload_file), onPressed: _upload)],
      header: root
          ? Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: SegmentedButton<Storage>(
                segments: [for (final s in Storage.values) ButtonSegment(value: s, label: Text(s.title))],
                selected: {_storage},
                onSelectionChanged: (s) => setState(() => _storage = s.single),
              ),
            )
          : null,
      builder: (folder) => [
        if (folder.entries.isEmpty) const Note('This folder is empty.'),
        for (final e in folder.entries)
          ListTile(
            leading: Icon(e.folder ? Icons.folder : Icons.insert_drive_file_outlined),
            title: Text(e.name),
            subtitle: e.folder
                ? null
                : Text([sizeText(e.size), if (e.changed case final t?) dateText(context, t)].join('  ·  ')),
            trailing: Icon(e.folder ? Icons.chevron_right : Icons.ios_share),
            onTap: () => _open(e),
          ),
        if (folder.free case final free?) Note('${sizeText(free)} free'),
      ],
    );
  }
}

/// "24/12/2026 14:05", as the iPhone writes dates.
String dateText(BuildContext context, DateTime t) =>
    '${MaterialLocalizations.of(context).formatCompactDate(t)} ${TimeOfDay.fromDateTime(t).format(context)}';
