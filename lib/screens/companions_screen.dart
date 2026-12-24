import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/companions_api.dart';
import '../api/pebble_api.dart';
import '../devices/devices.dart';
import 'common.dart';
import 'transfer.dart';

final companionsProvider = FutureProvider.autoDispose.family<CompanionFiles, String>(
  (ref, id) async => (await ref.watch(routeProvider(id).future)).api.companionFiles(),
);

/// The companions paired with a device, the remotes that its CONTROL app learned, and a backup of both.
class CompanionsScreen extends ConsumerWidget {
  const CompanionsScreen(this.deviceId, {super.key});
  final String deviceId;

  static String _count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> backup(CompanionFiles files) {
      final now = DateTime.now();
      return fetchAndShare(
        context,
        ref,
        'companions-${now.toIso8601String().substring(0, 10)}.json',
        (to, _) => to.writeAsString(files.toBackup(now)),
      );
    }

    Future<void> restore() async {
      final picked = await ref.read(pickFilesProvider)(type: 'public.json');
      if (picked.isEmpty || !context.mounted) return;
      final files = await attempt(
        context,
        () async => CompanionFiles.fromBackup(
          utf8.decode([await for (final b in picked.first.read()) ...b], allowMalformed: true),
        ),
      );
      if (files == null || !context.mounted) return;
      final learned = files.learned;
      if (learned == null) return showError(context, const BoardError('The remotes in this backup are damaged.'));
      final yes = await confirm(
        context,
        'Restore ${_count(learned.length, 'remote')} and ${_count(files.paired.length, 'companion')}? They replace the '
            'ones on the device.',
        'Restore',
      );
      if (!yes || !context.mounted) return;
      final done = await withProgress(context, (_) async {
        await ref.read(callProvider(deviceId))((api) => api.restoreCompanions(files));
        return true;
      }, canCancel: false);
      if (!context.mounted) return;
      if (done != null) say(context, 'Restored.');
      ref.invalidate(companionsProvider(deviceId));
    }

    return DataScreen(
      title: 'Companions',
      deviceId: deviceId,
      data: companionsProvider(deviceId),
      builder: (files) {
        final paired = files.paired;
        final learned = files.learned;
        return [
          Heading('Companions', note: '${paired.length}'),
          if (paired.isEmpty) const Note('None is paired. The COMPANIONS app on the device pairs one.'),
          for (final c in paired)
            ListTile(
              leading: const Icon(Icons.memory),
              title: Text(c.name),
              subtitle: Text(
                [
                  [c.chip, if (c.firmware.isNotEmpty) 'firmware ${c.firmware}', c.mac].join('  ·  '),
                  ...c.modules,
                ].join('\n'),
              ),
            ),
          Heading('Remotes', note: learned == null ? null : '${learned.length}'),
          if (learned == null)
            const Note('The file of the remotes is damaged.')
          else if (learned.isEmpty)
            const Note('None yet. The CONTROL app on the device learns the keys of a remote.'),
          for (final r in learned ?? const <Remote>[])
            ExpansionTile(
              leading: const Icon(Icons.settings_remote_outlined),
              title: Text(r.name),
              subtitle: Text([_count(r.keys.length, 'key'), if (r.led.isNotEmpty) r.led].join('  ·  ')),
              children: [
                for (final k in r.keys)
                  ListTile(
                    title: Text(k.name),
                    subtitle: Text([k.code, if (k.raw.isNotEmpty) k.raw.join(' ')].join('\n')),
                  ),
              ],
            ),
          const Heading('Backup'),
          const Note('It has the pairing keys of the companions: keep the file private.'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 12,
              children: [
                FilledButton.tonal(
                  onPressed: files.companions == null && files.remotes == null ? null : () => backup(files),
                  child: const Text('Save a backup'),
                ),
                OutlinedButton(onPressed: restore, child: const Text('Restore')),
              ],
            ),
          ),
        ];
      },
    );
  }
}
