import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/files_api.dart';
import '../devices/devices.dart';
import 'common.dart';
import 'transfer.dart';

final midiProvider = FutureProvider.autoDispose.family<List<MidiSong>, String>(
  (ref, id) async => (await ref.watch(routeProvider(id).future)).api.midiSongs(),
);

/// The MIDI songs that TILES plays.
class MidiScreen extends ConsumerWidget {
  const MidiScreen(this.deviceId, {super.key});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final call = ref.watch(callProvider(deviceId));

    Future<void> upload() async {
      final files = await ref.read(pickFilesProvider)(type: 'public.midi-audio');
      if (files.isEmpty || !context.mounted) return;
      await withProgress(context, (t) async {
        for (final f in files) {
          await call((api) => api.sendMidi(f, transfer: t));
        }
      });
      if (context.mounted) ref.invalidate(midiProvider(deviceId));
    }

    Future<void> delete(MidiSong song) async {
      if (!await confirm(context, 'Delete ${song.name} from the device?', 'Delete') || !context.mounted) return;
      await attempt(context, () => call((api) => api.deleteFile('/midi/${song.name}')));
      if (context.mounted) ref.invalidate(midiProvider(deviceId));
    }

    return DataScreen(
      title: 'MIDI songs',
      deviceId: deviceId,
      data: midiProvider(deviceId),
      actions: [IconButton(tooltip: 'Upload songs', icon: const Icon(Icons.upload_file), onPressed: upload)],
      builder: (songs) => [
        const Note(
          'TILES plays the first channel as tiles and the others as the band. On the device open TILES, then MY SONGS.',
        ),
        if (songs.isEmpty) const Note('No songs yet. Upload MIDI files of 256 KB or less.'),
        for (final s in songs)
          ListTile(
            key: ValueKey(s.name),
            leading: const Icon(Icons.piano),
            title: Text(s.name),
            subtitle: Text(s.about, style: s.good ? null : TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => fetchAndShare(
              context,
              ref,
              s.name,
              (to, t) => call((api) => api.fetchFile(Storage.board, '/midi/${s.name}', to, transfer: t)),
            ),
            trailing: IconButton(tooltip: 'Delete', icon: const Icon(Icons.delete_outline), onPressed: () => delete(s)),
          ),
      ],
    );
  }
}
