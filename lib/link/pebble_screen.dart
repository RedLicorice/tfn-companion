import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tfn_link/tfn_link.dart';

import 'link_provider.dart';

/// Link state, traffic and relay settings.
class PebbleScreen extends ConsumerStatefulWidget {
  const PebbleScreen({super.key});

  @override
  ConsumerState<PebbleScreen> createState() => _PebbleScreenState();
}

class _PebbleScreenState extends ConsumerState<PebbleScreen> {
  final _prefixes = TextEditingController();
  String? _prefixError;
  bool _prefixesLoaded = false;

  @override
  void dispose() {
    _prefixes.dispose();
    super.dispose();
  }

  Future<void> _save(LinkSettings s) async {
    final error = await ref.read(linkSettingsProvider.notifier).save(s);
    if (mounted) setState(() => _prefixError = error);
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(linkStatusProvider).value;
    final settings = ref.watch(linkSettingsProvider).value;
    if (settings != null && !_prefixesLoaded) {
      _prefixes.text = settings.vpnPrefixes;
      _prefixesLoaded = true;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('TFN Companion')),
      body: ListView(
        children: [
          if (status != null) _StatusCard(status),
          if (settings != null) ...[
            SwitchListTile(
              title: const Text('Relay'),
              subtitle: const Text('The pebble reaches the network through this iPhone'),
              value: settings.relayEnabled,
              onChanged: (v) => _save(settings.copyWith(relayEnabled: v)),
            ),
            const _Header('Reach'),
            SwitchListTile(
              title: const Text('Internet'),
              value: settings.internet,
              onChanged: (v) => _save(settings.copyWith(internet: v)),
            ),
            SwitchListTile(
              title: const Text('LAN'),
              value: settings.lan,
              onChanged: (v) => _save(settings.copyWith(lan: v)),
            ),
            SwitchListTile(
              title: const Text('VPN'),
              value: settings.vpn,
              onChanged: (v) => _save(settings.copyWith(vpn: v)),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                key: const Key('vpnPrefixes'),
                controller: _prefixes,
                textInputAction: TextInputAction.done,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: 'Extra VPN prefixes',
                  helperText: 'Comma-separated, e.g. 10.8.0.0/24',
                  errorText: _prefixError,
                ),
                onSubmitted: (v) => _save(settings.copyWith(vpnPrefixes: v.trim())),
              ),
            ),
            const _Header('Background'),
            SwitchListTile(
              title: const Text('Stay live'),
              subtitle: Text(
                status?.live == true
                    ? 'Live: the app stays awake for the pebble'
                    : 'Keeps the app awake so messages reach the pebble at once',
              ),
              value: settings.stayLive,
              onChanged: (v) => _save(settings.copyWith(stayLive: v)),
            ),
          ],
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

class _StatusCard extends StatelessWidget {
  const _StatusCard(this.s);
  final LinkStatus s;

  (String, String?) get _headline => switch ((s.bt, s.pebble)) {
    (BtState.off, _) => ('Bluetooth is off', 'Turn on Bluetooth to reach your pebble.'),
    (BtState.unauthorized, _) => ('Bluetooth not allowed', 'Allow Bluetooth for TFN Companion in Settings.'),
    (BtState.unsupported, _) => ('No Bluetooth LE', null),
    (_, PebbleState.none) => (
      'No pebble',
      'Pair your pebble in iOS Settings > Bluetooth and on the pebble in SETUP > IPHONE.',
    ),
    (_, PebbleState.connecting) => ('Looking for your pebble', null),
    (_, PebbleState.connected) => ('Connected', s.closedReason == null ? null : 'Relay stopped (${s.closedReason}).'),
    (_, PebbleState.relaying) => ('Relaying', null),
  };

  @override
  Widget build(BuildContext context) {
    final (title, detail) = _headline;
    final linked = s.pebble == PebbleState.connected || s.pebble == PebbleState.relaying;
    return Card(
      margin: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.headlineSmall),
            if (detail != null) Text(detail),
            if (linked) ...[
              const SizedBox(height: 8),
              Text('Pebble Wi-Fi: ${s.wifiIp ? 'on' : 'off'}'),
              Text('Open app: ${s.appId.isEmpty ? '-' : s.appId}'),
            ],
            if (s.pebble == PebbleState.relaying) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.south, size: 16),
                  Text(formatBytes(s.bytesIn)),
                  const SizedBox(width: 16),
                  const Icon(Icons.north, size: 16),
                  Text(formatBytes(s.bytesOut)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 512 -> "512 B", 2048 -> "2 KB", 3.5 MiB -> "3.5 MB".
String formatBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).round()} KB';
  return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
}
