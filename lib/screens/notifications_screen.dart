import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/pebble_api.dart';
import '../devices/devices.dart';
import 'common.dart';
import 'motion.dart';

final noticesProvider = AsyncNotifierProvider.autoDispose.family<NoticesNotifier, Notices, String>(NoticesNotifier.new);

class NoticesNotifier extends AsyncNotifier<Notices> {
  NoticesNotifier(this.id);
  final String id;

  @override
  Future<Notices> build() async => (await ref.watch(routeProvider(id).future)).api.notices();

  Future<void> setFilter(NoticeApp app, NoticeFilter f) async {
    await onRoute(ref, id, (api) => api.setFilter(app.id, f));
    final now = state.value;
    if (!ref.mounted || now == null) return;
    state = AsyncData((
      apps: [
        for (final a in now.apps) a.id == app.id ? NoticeApp(id: a.id, name: a.name, count: a.count, filter: f) : a,
      ],
      quiet: now.quiet,
    ));
  }

  Future<void> remove(NoticeApp app) => onRoute(ref, id, (api) => api.removeNoticeApp(app.id));

  /// Takes a removed app off the screen, once its row is gone.
  void drop(NoticeApp app) {
    final now = state.value;
    if (!ref.mounted || now == null) return;
    state = AsyncData((
      apps: [
        for (final a in now.apps)
          if (a.id != app.id) a,
      ],
      quiet: now.quiet,
    ));
  }

  Future<void> setQuiet(QuietHours q) async {
    final saved = await onRoute(ref, id, (api) => api.setQuiet(q));
    final now = state.value;
    if (ref.mounted && now != null) state = AsyncData((apps: now.apps, quiet: saved));
  }
}

/// Which iPhone apps reach a board, and when it stays quiet.
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen(this.deviceId, {super.key});
  final String deviceId;

  static TimeOfDay _time(int minutes) => TimeOfDay(hour: minutes ~/ 60 % 24, minute: minutes % 60);

  static String _name(NoticeApp a) => a.name.isEmpty ? a.id : a.name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notices = ref.watch(noticesProvider(deviceId));

    Future<bool> change(Future<void> Function(NoticesNotifier n) action) async {
      try {
        await action(ref.read(noticesProvider(deviceId).notifier));
        return true;
      } on Exception catch (e) {
        if (context.mounted) showError(context, e);
        return false;
      }
    }

    Future<bool> remove(NoticeApp app) async {
      final sure =
          app.filter == NoticeFilter.on ||
          (await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text('Remove ${_name(app)}?'),
                  content: const Text(
                    'The device forgets this setting: the next notification of the app alerts again and puts it back in '
                    'the list. To keep it quiet, leave it here.',
                  ),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                    FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
                  ],
                ),
              ) ??
              false);
      return sure && await change((n) => n.remove(app));
    }

    Future<void> pick(QuietHours q, {required bool from}) async {
      final t = await showTimePicker(context: context, initialTime: _time(from ? q.from : q.to));
      if (t == null) return;
      final minutes = t.hour * 60 + t.minute;
      await change((n) => n.setQuiet(QuietHours(on: q.on, from: from ? minutes : q.from, to: from ? q.to : minutes)));
    }

    return Scaffold(
      appBar: AppBar(title: const Text('iPhone notifications')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(noticesProvider(deviceId).future).then((_) {}, onError: (_) {}),
        child: DevicePane(
          deviceId: deviceId,
          value: notices,
          builder: (value) => ListView(
            children: [
              SwitchListTile(
                title: const Text('Do not disturb'),
                value: value.quiet.on,
                onChanged: (v) =>
                    change((n) => n.setQuiet(QuietHours(on: v, from: value.quiet.from, to: value.quiet.to))),
              ),
              ListTile(
                enabled: value.quiet.on,
                title: const Text('From'),
                trailing: Text(_time(value.quiet.from).format(context)),
                onTap: () => pick(value.quiet, from: true),
              ),
              ListTile(
                enabled: value.quiet.on,
                title: const Text('To'),
                trailing: Text(_time(value.quiet.to).format(context)),
                onTap: () => pick(value.quiet, from: false),
              ),
              const Divider(),
              if (value.apps.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('Apps appear here after their first notification on this device.'),
                ),
              for (final a in value.apps)
                Appear(
                  key: ValueKey(a.id),
                  child: Dismissible(
                    key: ValueKey(a.id),
                    direction: DismissDirection.endToStart,
                    background: ColoredBox(
                      color: Theme.of(context).colorScheme.errorContainer,
                      child: const Align(
                        alignment: Alignment.centerRight,
                        child: Padding(padding: EdgeInsets.all(16), child: Icon(Icons.delete_outline)),
                      ),
                    ),
                    // The row slides out when the device has removed the app, else it slides back.
                    confirmDismiss: (_) => remove(a),
                    onDismissed: (_) => ref.read(noticesProvider(deviceId).notifier).drop(a),
                    child: ListTile(
                      title: Text(_name(a)),
                      trailing: DropdownButton<NoticeFilter>(
                        value: a.filter,
                        underline: const SizedBox(),
                        items: const [
                          DropdownMenuItem(value: NoticeFilter.on, child: Text('Alert')),
                          DropdownMenuItem(value: NoticeFilter.list, child: Text('List only')),
                          DropdownMenuItem(value: NoticeFilter.off, child: Text('Off')),
                        ],
                        onChanged: (f) => f == null ? null : change((n) => n.setFilter(a, f)),
                      ),
                    ),
                  ),
                ),
              if (value.apps.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'New apps appear here after their first notification. Swipe left to remove one.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
