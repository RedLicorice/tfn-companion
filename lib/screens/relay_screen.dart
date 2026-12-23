import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tfn_link/tfn_link.dart';

import '../link/link_provider.dart';

/// The Bluetooth relay: its settings and each board's traffic.
class RelayScreen extends ConsumerStatefulWidget {
  const RelayScreen({super.key});

  @override
  ConsumerState<RelayScreen> createState() => _RelayScreenState();
}

class _RelayScreenState extends ConsumerState<RelayScreen> {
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
      appBar: AppBar(title: const Text('Bluetooth relay')),
      body: ListView(
        children: [
          if (settings != null) ...[
            SwitchListTile(
              title: const Text('Relay'),
              subtitle: const Text('Your devices reach the network through this iPhone'),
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
                    ? 'Live: the app stays awake for your devices'
                    : 'Keeps the app awake so messages reach your devices at once',
              ),
              value: settings.stayLive,
              onChanged: (v) => _save(settings.copyWith(stayLive: v)),
            ),
          ],
          if (status != null && status.pebbles.isNotEmpty) ...[
            const _Header('Traffic'),
            for (final p in status.pebbles)
              ListTile(
                title: Text(p.name.isEmpty ? 'Unnamed device' : p.name),
                subtitle: Text('In ${formatBytes(p.bytesIn)}, out ${formatBytes(p.bytesOut)}'),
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

/// 512 -> "512 B", 2048 -> "2 KB", 3.5 MiB -> "3.5 MB".
String formatBytes(int n) {
  if (n < 1024) return '$n B';
  if (n < 1024 * 1024) return '${(n / 1024).round()} KB';
  return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
}
