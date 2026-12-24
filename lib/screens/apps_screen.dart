import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/apps_api.dart';
import '../api/files_api.dart';
import '../devices/devices.dart';
import 'account_screen.dart';
import 'common.dart';
import 'transfer.dart';

final appsProvider = FutureProvider.autoDispose.family<BoardApps, String>(
  (ref, id) async => (await ref.watch(routeProvider(id).future)).api.installedApps(),
);

enum _Do { open, account, move, remove }

/// The apps installed on a device: open, move, remove, install, and their accounts.
class AppsScreen extends ConsumerWidget {
  const AppsScreen(this.deviceId, {super.key});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final call = ref.watch(callProvider(deviceId));

    /// Does something slow on the device, says its answer and reads the list again.
    Future<void> change(Future<String> Function() action) async {
      final words = await withProgress(context, (_) => action(), canCancel: false);
      if (!context.mounted) return;
      if (words != null && words.isNotEmpty) say(context, words);
      ref.invalidate(appsProvider(deviceId));
    }

    Future<void> act(BoardApps all, InstalledApp app, _Do what) async {
      switch (what) {
        case _Do.open:
          final done = await attempt(context, () => call((api) => api.openApp(app.name)));
          if (done != null && context.mounted) say(context, '${app.name} opens on the device.');
        case _Do.account:
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => AccountScreen(deviceId, app: app.id, name: app.name),
            ),
          );
        case _Do.move:
          await change(
            () => call((api) => api.moveApp(app.id, app.place == Storage.card ? Storage.board : Storage.card)),
          );
        case _Do.remove:
          final yes = await confirm(context, 'Remove ${app.name}? Its saved scores stay on the device.', 'Remove');
          if (yes && context.mounted) await change(() => call((api) => api.removeApp(app.id)));
      }
    }

    Future<void> install() async {
      final all = ref.read(appsProvider(deviceId)).value;
      if (all == null) return;
      final files = await ref.read(pickFilesProvider)();
      if (files.isEmpty || !context.mounted) return;
      final package = await attempt(context, () => AppPackage.open(files, all.kind));
      if (package == null || !context.mounted) return;
      final to = all.card == null
          ? Storage.board
          : await showDialog<Storage>(
              context: context,
              builder: (context) => SimpleDialog(
                title: Text('Install ${package.id} on'),
                children: [
                  for (final s in Storage.values)
                    SimpleDialogOption(onPressed: () => Navigator.pop(context, s), child: Text(s.title)),
                ],
              ),
            );
      if (to == null || !context.mounted) return;
      final words = await withProgress(context, (t) => call((api) => api.installApp(package, to, transfer: t)));
      if (!context.mounted) return;
      if (words != null) say(context, words);
      ref.invalidate(appsProvider(deviceId));
    }

    return DataScreen(
      title: 'Apps',
      deviceId: deviceId,
      data: appsProvider(deviceId),
      actions: [IconButton(tooltip: 'Install an app file', icon: const Icon(Icons.add), onPressed: install)],
      builder: (all) => [
        Heading('Installed', note: '${all.apps.length}'),
        if (all.apps.isEmpty) const Note('No installed apps. The ones that come with the firmware are not listed.'),
        for (final a in all.apps)
          ListTile(
            key: ValueKey(a.id),
            title: Text(a.name),
            subtitle: Text.rich(
              TextSpan(
                text: [a.version, sizeText(a.size), if (a.place == Storage.card) 'SD card'].join('  ·  '),
                children: [
                  if (a.state != AppState.ok)
                    TextSpan(
                      text: '\n${a.state.words}',
                      style: a.state.runs ? null : TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                ],
              ),
            ),
            onTap: a.state.runs ? () => act(all, a, _Do.open) : null,
            trailing: PopupMenuButton<_Do>(
              onSelected: (d) => act(all, a, d),
              itemBuilder: (_) => [
                if (a.state.runs) const PopupMenuItem(value: _Do.open, child: Text('Open on the device')),
                if (a.hasAccount) const PopupMenuItem(value: _Do.account, child: Text('Account')),
                if (a.place == Storage.card || all.card != null)
                  PopupMenuItem(
                    value: _Do.move,
                    child: Text(a.place == Storage.card ? 'Move to the board' : 'Move to the SD card'),
                  ),
                if (!a.required) const PopupMenuItem(value: _Do.remove, child: Text('Remove')),
              ],
            ),
          ),
        const Heading('Space'),
        _Space(Storage.board.title, all.board),
        if (all.card case final card?) _Space(Storage.card.title, card) else const Note('No SD card.'),
        const Heading('Developer mode'),
        SwitchListTile(
          title: const Text('Run apps without a trusted signature'),
          subtitle: Text(
            all.developer ? 'Turn it off when you do not test apps.' : 'Only the device turns it on, in SETUP.',
          ),
          value: all.developer,
          onChanged: all.developer ? (_) => change(() => call((api) => api.developerOff())) : null,
        ),
      ],
    );
  }
}

class _Space extends StatelessWidget {
  const _Space(this.title, this.space);
  final String title;
  final Space space;

  @override
  Widget build(BuildContext context) => ListTile(
    title: Text(title),
    trailing: Text('${sizeText(space.free)} free of ${sizeText(space.total)}'),
    subtitle: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: LinearProgressIndicator(value: space.total == 0 ? 0 : 1 - space.free / space.total),
    ),
  );
}
