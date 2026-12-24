import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/apps_api.dart';
import '../devices/devices.dart';
import 'common.dart';

final accountProvider = FutureProvider.autoDispose.family<AppAccount, ({String device, String app})>(
  (ref, k) async => (await ref.watch(routeProvider(k.device).future)).api.account(k.app),
);

/// Opens a web page over the app, which stays awake behind it: the service sends the login back through it.
final openPageProvider = Provider<Future<void> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.inAppBrowserView),
);

/// The account that an app of the device uses.
class AccountScreen extends ConsumerStatefulWidget {
  const AccountScreen(this.deviceId, {required this.app, required this.name, super.key});

  final String deviceId;
  final String app;
  final String name;

  @override
  ConsumerState<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends ConsumerState<AccountScreen> {
  /// What the user typed and the device does not have yet: it stays when the device has to be reached again.
  final Map<String, String> _typed = {};

  @override
  Widget build(BuildContext context) {
    final key = accountProvider((device: widget.deviceId, app: widget.app));
    return DataScreen(
      title: widget.name,
      deviceId: widget.deviceId,
      data: key,
      builder: (account) => [
        if (account.status.isNotEmpty) ListTile(leading: const Icon(Icons.info_outline), title: Text(account.status)),
        if (account.help.isNotEmpty)
          Padding(padding: const EdgeInsets.all(16), child: LinkText(account.help, ref.read(openPageProvider))),
        // A new answer of the device starts the form over.
        _Form(key: ObjectKey(account), deviceId: widget.deviceId, app: widget.app, account: account, typed: _typed),
      ],
    );
  }
}

class _Form extends ConsumerStatefulWidget {
  const _Form({required this.deviceId, required this.app, required this.account, required this.typed, super.key});

  final String deviceId;
  final String app;
  final AppAccount account;
  final Map<String, String> typed;

  @override
  ConsumerState<_Form> createState() => _FormState();
}

class _FormState extends ConsumerState<_Form> {
  late final Map<String, TextEditingController> _text = {
    for (final f in widget.account.fields) f.key: TextEditingController(text: widget.typed[f.key] ?? f.value),
  };
  final Set<String> _shown = {};

  @override
  void dispose() {
    for (final t in _text.values) {
      t.dispose();
    }
    super.dispose();
  }

  Future<void> _send(Future<void> Function(DeviceCall call) action, String done) async {
    final sent = await attempt(context, () async {
      await action(ref.read(callProvider(widget.deviceId)));
      return true;
    });
    if (sent == null) return;
    widget.typed.clear();
    if (!mounted) return;
    say(context, done);
    ref.invalidate(accountProvider((device: widget.deviceId, app: widget.app)));
  }

  Widget _field(AccountField f) {
    final text = _text[f.key]!;
    if (f.choices.isNotEmpty) {
      return DropdownButtonFormField<String>(
        initialValue: f.choices.contains(text.text) ? text.text : null,
        decoration: InputDecoration(labelText: f.label),
        items: [for (final c in f.choices) DropdownMenuItem(value: c, child: Text(c))],
        onChanged: (v) => widget.typed[f.key] = text.text = v ?? '',
      );
    }
    final shown = _shown.contains(f.key);
    return TextField(
      controller: text,
      onChanged: (v) => widget.typed[f.key] = v,
      obscureText: f.secret && !shown,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        labelText: f.label,
        helperText: f.secret && f.set ? 'Saved. Type to change it.' : null,
        suffixIcon: f.secret
            ? IconButton(
                tooltip: shown ? 'Hide' : 'Show',
                icon: Icon(shown ? Icons.visibility_off : Icons.visibility),
                onPressed: () => setState(() => shown ? _shown.remove(f.key) : _shown.add(f.key)),
              )
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final f in account.fields) Padding(padding: const EdgeInsets.only(bottom: 16), child: _field(f)),
          if (account.fields.isNotEmpty) ...[
            FilledButton(
              onPressed: () => _send(
                (call) => call(
                  (api) => api.saveAccount(widget.app, {for (final e in _text.entries) e.key: e.value.text.trim()}),
                ),
                'Saved on the device.',
              ),
              child: const Text('Save'),
            ),
            TextButton(
              onPressed: () async {
                if (await confirm(context, 'Log out? The device forgets this account.', 'Log out')) {
                  await _send((call) => call((api) => api.logOut(widget.app)), 'Logged out.');
                }
              },
              child: const Text('Log out'),
            ),
          ],
          if (account.login case final login?)
            FilledButton.tonalIcon(
              icon: const Icon(Icons.open_in_new),
              label: const Text('Log in on the web'),
              onPressed: () => ref.read(openPageProvider)(login),
            ),
        ],
      ),
    );
  }
}

/// A text whose https:// addresses open.
class LinkText extends StatefulWidget {
  const LinkText(this.text, this.open, {super.key});
  final String text;
  final Future<void> Function(Uri) open;

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  static final _address = RegExp(r'https://[^\s),]+');
  final List<TapGestureRecognizer> _taps = [];
  late List<TextSpan> _spans;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _read();
  }

  @override
  void didUpdateWidget(LinkText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _read();
  }

  void _read() {
    _clear();
    final link = TextStyle(color: Theme.of(context).colorScheme.primary);
    _spans = [];
    widget.text.splitMapJoin(
      _address,
      onMatch: (m) {
        final tap = TapGestureRecognizer()..onTap = () => widget.open(Uri.parse(m[0]!));
        _taps.add(tap);
        _spans.add(TextSpan(text: m[0], style: link, recognizer: tap));
        return '';
      },
      onNonMatch: (t) {
        _spans.add(TextSpan(text: t));
        return '';
      },
    );
  }

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text.rich(TextSpan(children: _spans));
}
