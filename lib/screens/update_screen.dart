import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../api/pebble_api.dart';
import '../api/update_api.dart';
import '../devices/devices.dart';
import 'common.dart';

/// Opens the socket with the state of an update (a fake in the tests).
final updateSocketProvider = Provider<WebSocketChannel Function(Uri uri, Map<String, String> headers)>(
  (ref) =>
      (uri, headers) => IOWebSocketChannel.connect(uri, headers: headers, connectTimeout: bluetoothTimeout),
);

/// [live]: the device tells each change. [restarting]: it stopped in the middle of an install, as it does at the end.
typedef UpdateView = ({FirmwareUpdate update, bool live, bool restarting});

final updateProvider = AsyncNotifierProvider.autoDispose.family<UpdateNotifier, UpdateView, String>(UpdateNotifier.new);

class UpdateNotifier extends AsyncNotifier<UpdateView> {
  UpdateNotifier(this.id);
  final String id;

  /// A new firmware needs about this long to start; over Bluetooth its relay tells sooner that it is back.
  static const restartTime = Duration(seconds: 40);

  @override
  Future<UpdateView> build() async {
    final api = (await ref.watch(routeProvider(id).future)).api;
    final update = await api.update();
    if (ref.mounted) {
      ref.onDispose(() => _hold(api, false));
      _hold(api, update.state == UpdateState.loading);
      listenSelf((_, next) {
        final now = next.value;
        if (now != null) _hold(api, now.restarting || now.update.state == UpdateState.loading);
      });
      unawaited(_follow(api));
    }
    return (update: update, live: false, restarting: false);
  }

  bool _held = false;

  /// A device that installs answers no new request until it has restarted: its way counts as in use, so that a network
  /// event (the app comes back to the screen) does not take it for gone.
  void _hold(PebbleApi api, bool on) {
    if (on == _held) return;
    _held = on;
    api.running += on ? 1 : -1;
  }

  Future<void> _follow(PebbleApi api) async {
    final socket = ref.read(updateSocketProvider)(api.updateSocket, api.authorization);
    var over = false;
    void close() => unawaited(socket.sink.close().catchError((_) {}));
    ref.onDispose(() {
      over = true;
      close();
    });
    try {
      await socket.ready;
    } on Exception catch (e) {
      // A firmware from before the socket: the screen says how to ask again.
      debugPrint('G-OS no update socket: ${e.runtimeType}');
      return;
    }
    // The first answer has to be there before the changes to it.
    await future.then((_) {}, onError: (_) {});
    if (over) return;
    _show(live: true);
    socket.stream.listen(
      (message) {
        if (over || message is! String) return;
        try {
          _show(update: FirmwareUpdate.fromJson(jsonDecode(message) as Map<String, dynamic>));
        } on FormatException {
          debugPrint('G-OS update socket: not JSON');
        }
      },
      onError: (_) {},
      onDone: () {
        if (!over) _ended();
      },
    );
  }

  void _ended() {
    final restarting = state.value?.update.state == UpdateState.loading;
    _show(live: false, restarting: restarting);
    if (!restarting) return;
    final back = Timer(restartTime, () => ref.invalidate(routeProvider(id)));
    ref.onDispose(back.cancel);
  }

  void _show({FirmwareUpdate? update, bool? live, bool? restarting}) {
    final now = state.value;
    if (!ref.mounted || now == null) return;
    state = AsyncData((update: update ?? now.update, live: live ?? now.live, restarting: restarting ?? now.restarting));
  }

  Future<void> run(Future<FirmwareUpdate> Function(PebbleApi api) action) async =>
      _show(update: await onRoute(ref, id, action));
}

/// The firmware of a device: what runs, what is new, and its install.
class UpdateScreen extends ConsumerWidget {
  const UpdateScreen(this.deviceId, {super.key});
  final String deviceId;

  /// The firmware refuses an install below this, without the charger.
  static const _minBattery = 30;

  static String _when(BuildContext context, DateTime t) {
    final l = MaterialLocalizations.of(context);
    return '${l.formatMediumDate(t)}, ${l.formatTimeOfDay(TimeOfDay.fromDateTime(t), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
  }

  static String _name(BuildContext context, String version) => switch (FirmwareUpdate.builtAt(version)) {
    final t? => _when(context, t),
    null => version,
  };

  /// The device writes in capitals.
  static String _sentence(String s) => s.isEmpty ? 'It did not work.' : '${s[0]}${s.substring(1).toLowerCase()}.';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(updateProvider(deviceId));
    return Scaffold(
      appBar: AppBar(title: const Text('Firmware update')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(updateProvider(deviceId).future).then((_) {}, onError: (_) {}),
        child: DevicePane(
          deviceId: deviceId,
          value: view,
          builder: (view) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(bottom: 24),
            children: _rows(context, ref, view),
          ),
        ),
      ),
    );
  }

  List<Widget> _rows(BuildContext context, WidgetRef ref, UpdateView view) {
    final update = view.update;
    final busy = view.restarting || update.state == UpdateState.checking || update.state == UpdateState.loading;

    // [later]: what to say when the device cannot tell its changes.
    Future<void> run(Future<FirmwareUpdate> Function(PebbleApi api) action, {String? later}) async {
      final done = await attempt(context, () async {
        await ref.read(updateProvider(deviceId).notifier).run(action);
        return true;
      });
      if (done != null && later != null && !view.live && context.mounted) {
        say(context, later);
      }
    }

    Future<void> install() async {
      final info = ref.read(boardProvider(deviceId)).value?.info;
      if (info != null && !info.charging && info.battery >= 0 && info.battery < _minBattery) {
        return showError(context, const BoardError('Charge the device to $_minBattery% first, or plug it in.'));
      }
      final yes = await confirm(
        context,
        'Install the new firmware? The device downloads it and restarts. Over Bluetooth that takes some minutes: keep '
            'the iPhone near it. If it fails, the firmware of now stays.',
        'Install',
      );
      if (yes && context.mounted) {
        await run(
          (api) => api.installUpdate(),
          later: 'The device installs, and does not answer until it has restarted. Its own screen shows how far it is.',
        );
      }
    }

    final (IconData icon, String title, String detail) = view.restarting
        ? (Icons.restart_alt, 'Restarting with the new firmware', 'It comes back here by itself.')
        : switch (update.state) {
            UpdateState.idle => (Icons.system_update, 'Not checked yet', ''),
            UpdateState.checking => (Icons.sync, 'Looking for a new firmware', ''),
            UpdateState.latest => (Icons.check_circle_outline, 'Up to date', ''),
            UpdateState.ready => (
              Icons.new_releases_outlined,
              'New firmware: ${_name(context, update.offered)}',
              update.notes,
            ),
            UpdateState.loading => (
              Icons.downloading,
              switch (update.progress) {
                final p? => 'Installing: ${(p * 100).floor()}%',
                null => 'Installing',
              },
              'The device restarts when it is done.',
            ),
            UpdateState.failed => (Icons.error_outline, _sentence(update.message), ''),
          };

    return [
      ListTile(
        leading: const Icon(Icons.memory),
        title: const Text('Firmware now'),
        subtitle: Text(_name(context, update.version)),
      ),
      if (!update.can)
        const Note('This firmware takes no updates from a server.')
      else ...[
        ListTile(leading: Icon(icon), title: Text(title), subtitle: detail.isEmpty ? null : Text(detail)),
        if (busy)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: LinearProgressIndicator(
              value: update.state == UpdateState.loading && !view.restarting ? update.progress : null,
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            spacing: 12,
            children: [
              if (update.state == UpdateState.ready)
                FilledButton(onPressed: busy ? null : install, child: const Text('Install')),
              FilledButton.tonal(
                onPressed: busy
                    ? null
                    : () => run(
                        (api) => api.checkForUpdate(),
                        later: 'The device looks for it. Pull down to see what it found.',
                      ),
                child: const Text('Check now'),
              ),
            ],
          ),
        ),
        if (update.checked case final t?) Note('Last check: ${_when(context, t)}'),
        const Divider(),
        SwitchListTile(
          title: const Text('Check every day'),
          subtitle: const Text('The device tells you when there is a new firmware'),
          value: update.daily,
          onChanged: (on) => run((api) => api.setDailyCheck(on)),
        ),
        SwitchListTile(
          title: const Text('Install at night'),
          subtitle: const Text('At 03:10, on the charger, with the screen off'),
          value: update.atNight,
          onChanged: (on) => run((api) => api.setNightInstall(on)),
        ),
        ListTile(
          title: const Text('Server'),
          subtitle: Text(update.isPublic ? 'The public server of G-OS' : update.server.replaceAll(',', '\n')),
        ),
        if (!update.isPublic) ...[
          const Note('This one may work only at home. The public one works everywhere.'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: busy ? null : () => run((api) => api.usePublicServer()),
                child: const Text('Use the public server'),
              ),
            ),
          ),
        ],
      ],
    ];
  }
}
