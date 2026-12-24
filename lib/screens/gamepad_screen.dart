import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api/pad_api.dart';
import '../devices/devices.dart';
import 'common.dart';

final padProvider = FutureProvider.autoDispose.family<PadConfig, String>(
  (ref, id) async => (await ref.watch(routeProvider(id).future)).api.pad(),
);

/// The device as a Bluetooth gamepad: its name and its profiles.
class GamepadScreen extends ConsumerStatefulWidget {
  const GamepadScreen(this.deviceId, {super.key});
  final String deviceId;

  @override
  ConsumerState<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends ConsumerState<GamepadScreen> {
  /// The answer being edited: its values change in place, and a new answer starts over.
  PadConfig? _config;
  int _shown = 0;
  bool _changed = false;

  void _edit(VoidCallback change) => setState(() {
    change();
    _changed = true;
  });

  Future<void> _save(PadConfig c) async {
    if (c.problem case final problem?) return say(context, problem);
    final sent = c.toForm();
    final saved = await attempt(context, () async {
      await ref.read(callProvider(widget.deviceId))((api) => api.savePad(c));
      return true;
    });
    if (saved == null || !mounted) return;
    say(context, 'Saved. The device uses it now.');
    // Something may have changed since.
    setState(() => _changed = !mapEquals(sent, c.toForm()));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_changed,
    onPopInvokedWithResult: (popped, _) async {
      if (popped || !await confirm(context, 'Leave without saving?', 'Leave') || !context.mounted) return;
      setState(() => _changed = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) Navigator.pop(context);
      });
    },
    child: DataScreen(
      title: 'Gamepad',
      deviceId: widget.deviceId,
      data: padProvider(widget.deviceId),
      actions: [
        if (_config case final c?) TextButton(onPressed: _changed ? () => _save(c) : null, child: const Text('Save')),
      ],
      builder: _form,
    ),
  );

  Future<void> _wake() async {
    await attempt(context, () => ref.read(callProvider(widget.deviceId))((api) => api.openApp('GAMEPAD')));
    // The device answers before the app has opened, and over the network nothing tells when it has.
    await Future<void>.delayed(const Duration(seconds: 1));
    if (mounted) ref.invalidate(padProvider(widget.deviceId));
  }

  List<Widget> _form(PadConfig answer) {
    // What the user changed stays, also when the device had to be reached again.
    final c = _changed ? _config! : answer;
    if (!c.loaded) {
      return [
        const Note('The device reads its gamepad settings when its GAMEPAD app opens, which has not happened yet.'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: FilledButton(onPressed: _wake, child: const Text('Open GAMEPAD on the device')),
        ),
      ];
    }
    if (!identical(c, _config)) {
      _config = c;
      // The Save button is outside of this part.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _changed = false;
            _shown = c.active.clamp(0, c.profiles.length - 1);
          });
        }
      });
    }
    final p = c.profiles[_shown.clamp(0, c.profiles.length - 1)];
    List<Widget> fields(List<PadField> all) => [
      for (final f in all)
        if (f.modes.contains(p.mode) && p.values.containsKey(f.key)) _field(p, f),
    ];
    return [
      _Name(
        key: ObjectKey(c),
        label: 'Name in the Bluetooth list',
        value: c.name,
        max: PadConfig.maxName,
        onChanged: (v) => _edit(() => c.name = v),
      ),
      const Note('A computer that knows the old name can show it until you pair again.'),
      const Heading('Profiles'),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 8,
          children: [
            for (final (i, q) in c.profiles.indexed)
              ChoiceChip(
                avatar: i == c.active ? const Icon(Icons.check_circle) : null,
                showCheckmark: false,
                label: Text(q.name),
                selected: i == _shown,
                onSelected: (_) => setState(() => _shown = i),
              ),
          ],
        ),
      ),
      SwitchListTile(
        title: const Text('The device uses this profile'),
        value: c.active == _shown,
        // Another profile takes its place: this one cannot just stop.
        onChanged: c.active == _shown ? null : (_) => _edit(() => c.active = _shown),
      ),
      _Name(
        key: ObjectKey(p),
        label: 'Profile name',
        value: p.name,
        max: PadConfig.maxProfileName,
        onChanged: (v) => _edit(() => p.name = v),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: DropdownButtonFormField<PadMode>(
          key: ObjectKey(p),
          initialValue: p.mode,
          decoration: InputDecoration(labelText: 'Mode', helperText: p.mode.about),
          items: [for (final m in PadMode.values) DropdownMenuItem(value: m, child: Text(m.title))],
          onChanged: (m) => _edit(() => p.values['mode'] = m!.index),
        ),
      ),
      ...fields(padFields),
      const Heading('Gestures'),
      ...fields(padGestures),
    ];
  }

  Widget _field(PadProfile p, PadField f) {
    final value = p.values[f.key]!;
    void set(int v) => _edit(() => p.values[f.key] = v);
    // Its own line: the words of a choice can be as wide as the screen.
    Widget choice(Map<int, String> words) => Padding(
      key: ValueKey(f.key),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: DropdownButtonFormField<int>(
        key: ObjectKey(p),
        isExpanded: true,
        initialValue: words.containsKey(value) ? value : null,
        decoration: InputDecoration(labelText: f.label),
        items: [for (final e in words.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
        onChanged: (v) => set(v!),
      ),
    );
    return switch (f) {
      PadSwitch() => SwitchListTile(
        key: ValueKey(f.key),
        title: Text(f.label),
        value: value != 0,
        onChanged: (v) => set(v ? 1 : 0),
      ),
      PadChoice(:final choices) => choice(choices),
      PadButton(:final none) => choice({if (none) 0: 'None', for (var i = 1; i <= 16; i++) i: 'Button $i'}),
      PadRange(:final min, :final max, :final tenths) => ListTile(
        key: ValueKey(f.key),
        title: Text(f.label),
        trailing: Text(
          tenths ? (value / 10).toStringAsFixed(1) : '$value',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        subtitle: Slider(
          semanticFormatterCallback: (v) => '${f.label} ${tenths ? v / 10 : v.round()}',
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: max - min,
          value: value.clamp(min, max).toDouble(),
          onChanged: (v) => set(v.round()),
        ),
      ),
    };
  }
}

/// A name of the firmware: plain letters only.
class _Name extends StatelessWidget {
  const _Name({required this.label, required this.value, required this.max, required this.onChanged, super.key});

  final String label;
  final String value;
  final int max;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
    child: TextFormField(
      initialValue: value,
      maxLength: max,
      autocorrect: false,
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[ -~]'))],
      decoration: InputDecoration(labelText: label),
      onChanged: onChanged,
    ),
  );
}
