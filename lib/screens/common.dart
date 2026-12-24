import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';

import '../api/pebble_api.dart';
import '../devices/devices.dart';
import '../devices/store.dart';
import 'motion.dart';

/// The error itself: Riverpod wraps the errors that pass from one provider to another.
Object cause(Object error) {
  var e = error;
  while (e is ProviderException) {
    e = e.exception;
  }
  return e;
}

/// The words for an error: a board's own, or none of our business.
String describe(Object error) => switch (cause(error)) {
  final PebbleException e => e.message,
  _ => 'Something went wrong.',
};

void showError(BuildContext context, Object error) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(describe(error))));
}

/// Runs [action] and shows why it failed; null then.
Future<T?> attempt<T>(BuildContext context, Future<T> Function() action) async {
  try {
    return await action();
  } on Cancelled {
    return null;
  } on Exception catch (e) {
    if (context.mounted) showError(context, e);
    return null;
  }
}

void say(BuildContext context, String words) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(words)));

Future<bool> confirm(BuildContext context, String question, String yes) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: Text(question),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

/// A screen with one answer of a device: a pull asks again.
class DataScreen<T> extends ConsumerWidget {
  const DataScreen({
    required this.title,
    required this.deviceId,
    required this.data,
    required this.builder,
    this.actions = const [],
    this.header,
    this.bottom,
    super.key,
  });

  final String title;
  final String deviceId;
  final FutureProvider<T> data;
  final List<Widget> Function(T data) builder;
  final List<Widget> actions;

  /// Stays above the answer, also while it loads.
  final Widget? header;
  final Widget? bottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    bottomNavigationBar: bottom,
    body: Column(
      children: [
        ?header,
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(data.future).then((_) {}, onError: (_) {}),
            child: DevicePane(
              deviceId: deviceId,
              value: ref.watch(data),
              builder: (value) => ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.only(bottom: 24),
                children: builder(value),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

/// The title of a part of a list.
class Heading extends StatelessWidget {
  const Heading(this.text, {this.note, super.key});
  final String text;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
      child: Row(
        children: [
          Expanded(child: Text(text, style: theme.textTheme.titleMedium)),
          if (note case final n?) Text(n, style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

/// A quiet line of a list: an empty list, a hint.
class Note extends StatelessWidget {
  const Note(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );
}

/// Shows what a device answered. An error replaces older data: a device that stopped answering must not look
/// connected.
class DevicePane<T> extends ConsumerWidget {
  const DevicePane({required this.deviceId, required this.value, required this.builder, super.key});

  final String deviceId;
  final AsyncValue<T> value;
  final Widget Function(T data) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AnimatedSwitcher(duration: motion(context, gentle), switchInCurve: motionCurve, child: _pane(ref));

  Widget _pane(WidgetRef ref) => switch (value) {
    AsyncValue(:final error?, isLoading: false) => ListView(
      key: const ValueKey('error'),
      physics: const AlwaysScrollableScrollPhysics(),
      children: [ErrorPane(error: error, deviceId: deviceId, onRetry: () => ref.invalidate(routeProvider(deviceId)))],
    ),
    AsyncValue(hasValue: true, :final value) => KeyedSubtree(key: const ValueKey('data'), child: builder(value as T)),
    _ => Waking(
      key: const ValueKey('waking'),
      name: ref.watch(devicesProvider).value?.where((d) => d.id == deviceId).firstOrNull?.name ?? 'the device',
    ),
  };
}

/// What went wrong, with the way out: the password, or another try.
class ErrorPane extends ConsumerWidget {
  const ErrorPane({required this.error, required this.deviceId, required this.onRetry, super.key});

  final Object error;
  final String deviceId;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needsPassword = cause(error) is PasswordNeeded;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          Icon(needsPassword ? Icons.lock_outline : Icons.cloud_off, size: 40),
          const SizedBox(height: 12),
          Text(describe(error), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: needsPassword ? () => askPassword(context, ref, deviceId) : onRetry,
            child: Text(needsPassword ? 'Enter password' : 'Try again'),
          ),
        ],
      ),
    );
  }
}

/// Asks for the web password of a device, saves it and connects again.
Future<void> askPassword(BuildContext context, WidgetRef ref, String deviceId) async {
  final password = await showDialog<String>(context: context, builder: (_) => const _PasswordDialog());
  if (password == null || password.isEmpty) return;
  await ref.read(deviceStoreProvider).setPassword(deviceId, password);
  ref.invalidate(routeProvider(deviceId));
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog();

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _text = TextEditingController();
  bool _shown = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Web password'),
    content: TextField(
      controller: _text,
      autofocus: true,
      obscureText: !_shown,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        helperText: 'The one set on the device. Kept in the Keychain.',
        suffixIcon: IconButton(
          tooltip: _shown ? 'Hide password' : 'Show password',
          icon: Icon(_shown ? Icons.visibility_off : Icons.visibility),
          onPressed: () => setState(() => _shown = !_shown),
        ),
      ),
      onSubmitted: (v) => Navigator.pop(context, v),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: const Text('Save')),
    ],
  );
}
