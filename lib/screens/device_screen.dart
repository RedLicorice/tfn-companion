import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/pebble_api.dart';
import '../devices/devices.dart';
import '../link/link_provider.dart';
import 'apps_screen.dart';
import 'common.dart';
import 'companions_screen.dart';
import 'devices_screen.dart';
import 'files_screen.dart';
import 'gamepad_screen.dart';
import 'midi_screen.dart';
import 'motion.dart';
import 'notifications_screen.dart';
import 'songs_screen.dart';
import 'update_screen.dart';
import 'walkie_screen.dart';

enum _Action { password, remove }

/// One device: its state, its controls and the functions of its firmware.
class DeviceScreen extends ConsumerWidget {
  const DeviceScreen(this.id, {super.key});
  final String id;

  Future<void> _menu(BuildContext context, WidgetRef ref, _Action action) async {
    switch (action) {
      case _Action.password:
        await askPassword(context, ref, id);
      case _Action.remove:
        final device = ref.read(devicesProvider).value?.where((d) => d.id == id).firstOrNull;
        if (device == null) return;
        final yes = await confirm(
          context,
          'Remove ${device.name} from this app? While it stays paired in the iOS Settings > Bluetooth, it comes back when '
              'it connects.',
          'Remove',
        );
        if (!yes || !context.mounted) return;
        await ref.read(devicesProvider.notifier).remove(device);
        if (context.mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final row = ref.watch(deviceRowsProvider).where((r) => r.device?.id == id).firstOrNull;
    final relay = ref.watch(linkSettingsProvider).value?.relayEnabled ?? true;
    final board = ref.watch(boardProvider(id));
    return Scaffold(
      appBar: AppBar(
        actions: [
          PopupMenuButton<_Action>(
            onSelected: (a) => _menu(context, ref, a),
            itemBuilder: (_) => const [
              PopupMenuItem(value: _Action.password, child: Text('Web password')),
              PopupMenuItem(value: _Action.remove, child: Text('Remove')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (row != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: DeviceCard(row, relayOn: relay),
            ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                ref.invalidate(routeProvider(id));
                await ref.read(boardProvider(id).future).then((_) {}, onError: (_) {});
              },
              child: DevicePane(deviceId: id, value: board, builder: (value) => _Body(id, value)),
            ),
          ),
        ],
      ),
    );
  }
}

class _Body extends ConsumerWidget {
  const _Body(this.id, this.board);

  final String id;
  final BoardState board;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = board.info;
    final controls = board.controls;
    final sections = ref.watch(sectionsProvider(id));
    final known = {
      for (final d in ref.watch(devicesProvider).value ?? const []) ...[d.wifi, d.address],
    };

    Future<void> run(Future<BoardControls> Function(PebbleApi api) action) async {
      try {
        await ref.read(boardProvider(id).notifier).run(action);
      } on Exception catch (e) {
        if (context.mounted) showError(context, e);
      }
    }

    Future<void> runAfter(String question, String yes, Future<BoardControls> Function(PebbleApi api) action) async {
      if (await confirm(context, question, yes)) await run(action);
    }

    Future<void> openApp() async {
      final app = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => ListView(
          children: [for (final a in controls.apps) ListTile(title: Text(a), onTap: () => Navigator.pop(context, a))],
        ),
      );
      if (app != null) await run((api) => api.openApp(app));
    }

    return ListView(
      children: [
        ListTile(
          title: Text(info.model),
          subtitle: Text(
            [
              if (info.battery >= 0) 'Battery ${info.battery}%${info.charging ? ', charging' : ''}',
              'Firmware ${info.firmware}',
              'Connected over ${board.bluetooth ? 'Bluetooth' : 'the network'}',
            ].join('\n'),
          ),
        ),
        _Level(
          icon: Icons.brightness_6,
          label: 'Brightness',
          value: controls.brightness,
          min: BoardControls.minBrightness,
          max: BoardControls.maxBrightness,
          onSet: (v) => run((api) => api.setBrightness(v)),
        ),
        _Level(
          icon: controls.muted ? Icons.volume_off : Icons.volume_up,
          label: 'Volume',
          value: controls.volume,
          min: 0,
          max: BoardControls.maxVolume,
          onSet: (v) => run((api) => api.setVolume(v)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            spacing: 8,
            children: [
              ActionChip(
                label: Text(controls.screenOn ? 'Screen off' : 'Screen on'),
                onPressed: () => run((api) => api.setScreen(!controls.screenOn)),
              ),
              ActionChip(
                label: const Text('Find it'),
                onPressed: () => run((api) async {
                  await api.locate(5);
                  return controls;
                }),
              ),
              ActionChip(
                label: const Text('Restart'),
                onPressed: () => runAfter('Restart ${info.name}?', 'Restart', (api) => api.restart()),
              ),
              ActionChip(
                label: const Text('Power off'),
                onPressed: () => runAfter(
                  'Power off ${info.name}? Only its own button turns it on again.',
                  'Power off',
                  (api) => api.powerOff(),
                ),
              ),
            ],
          ),
        ),
        ListTile(
          leading: const Icon(Icons.apps),
          title: const Text('Open an app on the device'),
          subtitle: Text('Open now: ${controls.app}'),
          onTap: openApp,
        ),
        ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: const Text('iPhone notifications'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => NotificationsScreen(id))),
        ),
        ListTile(
          leading: const Icon(Icons.system_update),
          title: const Text('Firmware update'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => UpdateScreen(id))),
        ),
        const Divider(),
        if (sections.hasError && !sections.isLoading)
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('Its functions did not load. Tap to try again.'),
            onTap: () => ref.invalidate(sectionsProvider(id)),
          )
        else if (!sections.hasValue)
          const ListTile(leading: Icon(Icons.more_horiz), title: Text('Loading its functions')),
        for (final (i, s) in (sections.value ?? const <Section>[]).indexed)
          Appear(
            key: ValueKey(s.path),
            index: i,
            child: switch (_screens[s.path]) {
              (final icon, final screen) => ListTile(
                leading: Icon(icon),
                title: Text(s.title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen(id))),
              ),
              null => ListTile(
                enabled: false,
                leading: const Icon(Icons.block),
                title: Text(s.title),
                subtitle: const Text('This app does not have it yet'),
              ),
            },
          ),
        for (final n in info.neighbours)
          if (!known.contains(n.ip))
            ListTile(
              leading: const Icon(Icons.add),
              title: Text('Add ${n.name.isEmpty ? n.ip : n.name}'),
              subtitle: const Text('Another G-OS device it can see'),
              onTap: () => showAddDevice(context, ref, address: n.ip),
            ),
      ],
    );
  }

  /// The functions by their address in the menu of the firmware.
  static final Map<String, (IconData, Widget Function(String id))> _screens = {
    '/files': (Icons.folder_outlined, FilesScreen.new),
    '/': (Icons.music_note, SongsScreen.new),
    '/#midi': (Icons.piano, MidiScreen.new),
    '/walkie': (Icons.record_voice_over_outlined, WalkieScreen.new),
    '/apps': (Icons.widgets_outlined, AppsScreen.new),
    '/companions': (Icons.devices_other, CompanionsScreen.new),
    '/pad': (Icons.sports_esports_outlined, GamepadScreen.new),
  };
}

/// A slider that sends its value once, when the finger lifts.
class _Level extends StatefulWidget {
  const _Level({
    required this.icon,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onSet,
  });

  final IconData icon;
  final String label;
  final int value;
  final int min;
  final int max;
  final Future<void> Function(int value) onSet;

  @override
  State<_Level> createState() => _LevelState();
}

class _LevelState extends State<_Level> {
  double? _dragged;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: AnimatedSwitcher(
      duration: motion(context, quick),
      child: Icon(widget.icon, key: ValueKey(widget.icon)),
    ),
    title: Text(widget.label),
    // The thumb glides to a level that the device reports, and sticks to a finger.
    subtitle: TweenAnimationBuilder<double>(
      tween: Tween(end: (_dragged ?? widget.value.toDouble()).clamp(widget.min.toDouble(), widget.max.toDouble())),
      duration: _dragged == null ? motion(context, gentle) : Duration.zero,
      curve: motionCurve,
      builder: (context, shown, _) => Slider(
        semanticFormatterCallback: (v) => '${widget.label} ${v.round()}',
        value: shown,
        min: widget.min.toDouble(),
        max: widget.max.toDouble(),
        onChanged: (v) => setState(() => _dragged = v),
        onChangeEnd: (v) async {
          await widget.onSet(v.round());
          if (mounted) setState(() => _dragged = null);
        },
      ),
    ),
  );
}
