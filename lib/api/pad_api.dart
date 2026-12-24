import 'pebble_api.dart';

/// How a profile of the gamepad works: the order of the firmware's PAD_MODE.
enum PadMode {
  joystick('Retro joystick', 'Tilt to move, touch to fire'),
  buttons('Buttons', 'D-pad, A B X Y, select, start'),
  motion('Motion', 'Tilt is a stick, gestures are buttons'),
  move('Retro move', 'Move the device itself to move, touch to fire');

  const PadMode(this.title, this.about);
  final String title;
  final String about;
}

/// A setting of a profile, as the web page of the firmware offers it (pad_config.c): in which modes, and what values.
sealed class PadField {
  const PadField(this.key, this.label, this.modes);
  final String key;
  final String label;
  final Set<PadMode> modes;
}

class PadChoice extends PadField {
  const PadChoice(super.key, super.label, super.modes, this.choices);

  /// The words of each value.
  final Map<int, String> choices;
}

class PadSwitch extends PadField {
  const PadSwitch(super.key, super.label, super.modes);
}

class PadRange extends PadField {
  const PadRange(super.key, super.label, super.modes, this.min, this.max, {this.tenths = false});
  final int min;
  final int max;

  /// The value counts tenths.
  final bool tenths;
}

/// A gamepad button; [none] when the setting may do nothing.
class PadButton extends PadField {
  const PadButton(super.key, super.label, super.modes, {this.none = true});
  final bool none;
}

const _joystick = PadMode.joystick;
const _buttons = PadMode.buttons;
const _motion = PadMode.motion;
const _move = PadMode.move;
const _all = {_joystick, _buttons, _motion, _move};
const _retro = {_joystick, _move};
const _tilt = {_joystick, _motion};
const _gestures = {_joystick, _buttons, _motion};

const padFields = <PadField>[
  PadChoice('dirs', 'Directions', {_joystick, _buttons, _move}, {4: 'Up, down, left, right', 8: 'With diagonals'}),
  PadRange('dead', 'Dead zone (degrees)', _tilt, 0, 30),
  PadRange('range', 'Tilt for a full move (degrees)', _tilt, 5, 60),
  PadChoice('mstyle', 'Move style', {_move}, {0: 'Hold: while it moves', 1: 'Latch: until the next move'}),
  PadRange('msens', 'Move sensitivity (9: small moves)', {_move}, 1, 9),
  PadSwitch('invx', 'Invert left and right', {_joystick, _motion, _move}),
  PadSwitch('invy', 'Invert forward and back', {_joystick, _motion, _move}),
  PadButton('fire', 'Fire button', _retro, none: false),
  PadRange('auto', 'Auto fire (shots per second)', _retro, 0, 20),
  PadSwitch('usey', 'Forward and back tilt moves the stick too', {_motion}),
  PadChoice('touch', 'Screen', {_motion}, {0: 'Two halves', 1: 'Touchpad: right stick', 2: 'One button'}),
  PadButton('bl', 'Left half, tap or whole screen', {_motion}),
  PadButton('br', 'Right half', {_motion}),
];

/// The gestures, under a title of their own.
const padGestures = <PadField>[
  PadButton('gu', 'Jerk up', _gestures),
  PadButton('gd', 'Jerk down', _gestures),
  PadButton('gl', 'Jerk left', _gestures),
  PadButton('gr', 'Jerk right', _gestures),
  PadButton('gk', 'Knock on the back', _all),
  PadButton('gs', 'Hard shake', _gestures),
  PadButton('gn', 'Snap (a fast move, then stop)', _gestures),
  PadRange('hg', 'Jerk strength (g)', _all, 13, 60, tenths: true),
  PadSwitch('click', 'Click sound for screen buttons', _all),
];

class PadProfile {
  PadProfile(this.name, this.values);

  String name;

  /// Every number of the profile by its key, also those that this app does not know.
  final Map<String, int> values;

  PadMode get mode => PadMode.values[(values['mode'] ?? 0).clamp(0, PadMode.values.length - 1)];
}

class PadConfig {
  PadConfig({required this.name, required this.active, required this.profiles});

  factory PadConfig.fromJson(Map<String, dynamic> j) => PadConfig(
    name: j['name'] as String? ?? '',
    active: j['active'] as int? ?? 0,
    profiles: [
      for (final p in (j['profiles'] as List? ?? const []).cast<Map<String, dynamic>>())
        PadProfile(p['name'] as String? ?? '', {
          for (final e in p.entries)
            if (e.value case final int v) e.key: v,
        }),
    ],
  );

  /// The name in the Bluetooth list, and the limits of the firmware.
  String name;
  static const maxName = 29;
  static const maxProfileName = 12;

  int active;
  final List<PadProfile> profiles;

  /// The firmware reads its profiles only when its GAMEPAD app opens; before that it answers with empty ones.
  bool get loaded => profiles.any((p) => p.name.isNotEmpty);

  /// Why the board would refuse this, null when it is right.
  String? get problem {
    for (final p in profiles) {
      if (p.name.trim().isEmpty) return 'A profile needs a name.';
      if ((p.values['range'] ?? 60) <= (p.values['dead'] ?? 0) + 1) {
        return '${p.name}: the tilt for a full move must be more than the dead zone.';
      }
    }
    return null;
  }

  Map<String, String> toForm() => {
    'name': name,
    'active': '$active',
    for (final (i, p) in profiles.indexed) ...{
      'p${i}_name': p.name,
      for (final e in p.values.entries) 'p${i}_${e.key}': '${e.value}',
    },
  };
}

/// `/api/pad` (wifi_web.c, pad_config.c).
extension PadApi on PebbleApi {
  Future<PadConfig> pad() async => PadConfig.fromJson(await getJson('/api/pad'));

  Future<void> savePad(PadConfig c) => command('/api/pad', form: c.toForm());
}
