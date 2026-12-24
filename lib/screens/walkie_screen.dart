import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tfn_link/tfn_link.dart';

import '../api/walkie_api.dart';
import '../audio/walkie_sound.dart';
import '../devices/devices.dart';
import '../link/link_provider.dart';
import 'common.dart';
import 'motion.dart';

typedef WalkieState = ({Walkie walkie, Friends friends});

final walkieProvider = AsyncNotifierProvider.autoDispose.family<WalkieNotifier, WalkieState, String>(
  WalkieNotifier.new,
);

class WalkieNotifier extends AsyncNotifier<WalkieState> {
  WalkieNotifier(this.id);
  final String id;

  @override
  Future<WalkieState> build() async {
    final api = (await ref.watch(routeProvider(id).future)).api;
    // Over Bluetooth the board says when another app opens: TALKIE may have come or gone.
    final ble = (await ref.read(devicesProvider.future)).where((d) => d.id == id).firstOrNull?.bleId;
    ref.watch(
      linkStatusProvider.select(
        (s) => (s.value?.pebbles ?? const <PebbleStatus>[]).where((p) => p.id == ble).firstOrNull?.appId,
      ),
    );
    return (walkie: await api.walkie(), friends: await api.friends());
  }

  void _show({Walkie? walkie, Friends? friends}) {
    final now = state.value;
    if (!ref.mounted || now == null) return;
    state = AsyncData((walkie: walkie ?? now.walkie, friends: friends ?? now.friends));
  }

  Future<void> hearThem(bool on) async {
    await onRoute(ref, id, (api) => api.setHearThem(on));
    _show(walkie: state.value?.walkie.copyWith(hearThem: on));
  }

  Future<void> theyHearMe(bool on) async {
    await onRoute(ref, id, (api) => api.setTheyHearMe(on));
    _show(walkie: state.value?.walkie.copyWith(theyHearMe: on));
  }

  Future<void> remove(Friend f) async => _show(friends: await onRoute(ref, id, (api) => api.removeFriend(f.mac)));
}

/// Hear a device, talk through it, and see its friends.
class WalkieScreen extends ConsumerWidget {
  const WalkieScreen(this.deviceId, {super.key});
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(walkieProvider(deviceId));
    ref.listen(walkieSoundProvider(deviceId), (old, now) {
      if (now.error case final e? when e != old?.error) showError(context, e);
      // Listening opens TALKIE on the device, before its first sound.
      if (now.heard && old?.heard == false) ref.invalidate(walkieProvider(deviceId));
    });

    Future<void> change(Future<void> Function(WalkieNotifier n) action) =>
        attempt(context, () => action(ref.read(walkieProvider(deviceId).notifier)));

    Future<void> remove(Friend f) async {
      if (await confirm(context, 'Remove the friend ${f.name}?', 'Remove') && context.mounted) {
        await change((n) => n.remove(f));
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Walkie and friends')),
      // Here a message shows above the buttons, not over them.
      bottomNavigationBar: data.hasValue ? _Sound(deviceId) : null,
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(walkieProvider(deviceId).future).then((_) {}, onError: (_) {}),
        child: DevicePane(
          deviceId: deviceId,
          value: data,
          builder: (value) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              ..._talkie(value.walkie, change),
              const Heading('Friends'),
              ListTile(
                leading: const Icon(Icons.radio_button_checked),
                title: Text(value.friends.name),
                subtitle: Text('This device  ·  ${value.friends.mac}'),
              ),
              if (value.friends.friends.isEmpty) const Note('No friends yet. Devices meet in the FRIENDS app.'),
              for (final f in value.friends.friends)
                ListTile(
                  key: ValueKey(f.mac),
                  leading: Icon(
                    f.near ? Icons.person : Icons.person_outline,
                    color: f.near ? Theme.of(context).colorScheme.primary : null,
                  ),
                  title: Text(f.name),
                  subtitle: Text(f.near ? 'Near  ·  ${f.mac}' : f.mac),
                  trailing: IconButton(
                    tooltip: 'Remove',
                    icon: const Icon(Icons.person_remove_outlined),
                    onPressed: () => remove(f),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _talkie(Walkie w, Future<void> Function(Future<void> Function(WalkieNotifier n)) change) {
    if (!w.open) return const [Note('TALKIE is not open on the device.')];
    if (!w.paired) return const [Note('TALKIE looks for a friend.')];
    return [
      ListTile(
        leading: const Icon(Icons.record_voice_over_outlined),
        title: Text('TALKIE with ${w.peer}'),
        subtitle: w.talking.isEmpty ? null : Text('Talking: ${w.talking}'),
      ),
      SwitchListTile(
        title: const Text('I hear them'),
        value: w.hearThem,
        onChanged: (v) => change((n) => n.hearThem(v)),
      ),
      SwitchListTile(
        title: const Text('They hear me'),
        value: w.theyHearMe,
        onChanged: (v) => change((n) => n.theyHearMe(v)),
      ),
    ];
  }
}

/// Listen, and hold to talk.
class _Sound extends ConsumerWidget {
  const _Sound(this.deviceId);
  final String deviceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sound = ref.watch(walkieSoundProvider(deviceId));
    final control = ref.read(walkieSoundProvider(deviceId).notifier);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ValueListenableBuilder(
                valueListenable: control.level,
                // Speech is far below full scale: three times the level fills the bar.
                builder: (context, v, _) => LinearProgressIndicator(value: (v * 3).clamp(0, 1)),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                      icon: Icon(sound.listening ? Icons.hearing : Icons.hearing_disabled),
                      label: Text(sound.listening ? 'Listening' : 'Listen'),
                      onPressed: () => control.listen(!sound.listening),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: 'Hold to talk',
                      excludeSemantics: true,
                      child: Listener(
                        onPointerDown: (_) => control.talk(true),
                        onPointerUp: (_) => control.talk(false),
                        onPointerCancel: (_) => control.talk(false),
                        child: AnimatedContainer(
                          duration: motion(context, quick),
                          height: 56,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: sound.talking ? colors.error : colors.primary,
                            borderRadius: BorderRadius.circular(28),
                          ),
                          child: Text(
                            sound.talking ? 'Talking' : 'Hold to talk',
                            style: Theme.of(
                              context,
                            ).textTheme.labelLarge?.copyWith(color: sound.talking ? colors.onError : colors.onPrimary),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
