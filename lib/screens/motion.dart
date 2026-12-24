import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The motion of the app: one curve and two lengths. Everything stands still with Reduce Motion on.
const motionCurve = Curves.easeOutCubic;
const quick = Duration(milliseconds: 200);
const gentle = Duration(milliseconds: 380);

Duration motion(BuildContext context, Duration d) => MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;

/// A row that opens and fades in when it joins a list, [index] rows after the first one.
class Appear extends StatefulWidget {
  const Appear({required this.child, this.index = 0, super.key});

  final Widget child;
  final int index;

  @override
  State<Appear> createState() => _AppearState();
}

class _AppearState extends State<Appear> with SingleTickerProviderStateMixin {
  static const _step = Duration(milliseconds: 35);

  late final _late = _step * math.min(widget.index, 8);
  late final _controller = AnimationController(vsync: this, duration: gentle + _late);
  late final _shown = CurvedAnimation(
    parent: _controller,
    curve: Interval(_late.inMilliseconds / (gentle + _late).inMilliseconds, 1, curve: motionCurve),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    MediaQuery.disableAnimationsOf(context) ? _controller.value = 1 : unawaited(_controller.forward());
  }

  @override
  void dispose() {
    _shown.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: _shown,
    child: SizeTransition(sizeFactor: _shown, alignment: Alignment.topCenter, child: widget.child),
  );
}

/// A device that the app is trying to reach: the round pebble, with rings that go out to it and come back.
class Waking extends StatefulWidget {
  const Waking({required this.name, super.key});

  final String name;

  /// The words change after this long: a sleeping device over Bluetooth needs several seconds.
  static const patience = Duration(seconds: 3);

  @override
  State<Waking> createState() => _WakingState();
}

class _WakingState extends State<Waking> with SingleTickerProviderStateMixin {
  late final _rings = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));
  Timer? _timer;
  bool _slow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(Waking.patience, () => setState(() => _slow = true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _rings
        ..stop()
        ..value = 0.5;
    } else if (!_rings.isAnimating) {
      unawaited(_rings.repeat());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _rings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              size: const Size.square(176),
              painter: _Rings(_rings, theme.colorScheme.primary, theme.colorScheme.surfaceContainerHighest),
            ),
          ),
          const SizedBox(height: 16),
          AnimatedSwitcher(
            duration: motion(context, gentle),
            child: Text(
              _slow ? 'Waking it up. This can take a few seconds over Bluetooth' : 'Reaching ${widget.name}',
              key: ValueKey(_slow),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

class _Rings extends CustomPainter {
  _Rings(this.turn, this.color, this.body) : super(repaint: turn);

  final Animation<double> turn;
  final Color color;
  final Color body;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final edge = size.width / 2;
    final pebble = edge * 0.4;
    for (var i = 0; i < 3; i++) {
      final t = (turn.value + i / 3) % 1;
      canvas.drawCircle(
        center,
        pebble + (edge - pebble - 1) * motionCurve.transform(t),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = color.withValues(alpha: 0.7 * (1 - t) * math.min(1, t * 6)),
      );
    }
    canvas
      ..drawCircle(center, pebble, Paint()..color = body)
      ..drawCircle(
        center,
        pebble,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = color,
      );
  }

  @override
  bool shouldRepaint(_Rings old) => old.color != color || old.body != body;
}
