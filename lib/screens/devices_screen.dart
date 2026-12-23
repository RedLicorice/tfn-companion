import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tfn_link/tfn_link.dart';

import '../api/pebble_api.dart';
import '../devices/devices.dart';
import '../link/link_provider.dart';
import 'common.dart';
import 'device_screen.dart';
import 'relay_screen.dart';

/// Every TFN OS device the app knows.
class DevicesScreen extends ConsumerWidget {
  const DevicesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(deviceRowsProvider);
    final bt = ref.watch(linkStatusProvider).value?.bt;
    final relay = ref.watch(linkSettingsProvider).value?.relayEnabled ?? true;
    return Scaffold(
      appBar: AppBar(
        title: const Text('TFN Companion'),
        actions: [
          IconButton(
            tooltip: 'Bluetooth relay',
            icon: const Icon(Icons.settings_bluetooth),
            onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const RelayScreen())),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('Add device'),
        onPressed: () => showAddDevice(context, ref),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 88),
        children: [
          if (_bluetoothProblem(bt) case final String problem)
            ListTile(leading: const Icon(Icons.bluetooth_disabled), title: Text(problem)),
          if (rows.isEmpty) const _Empty(),
          for (final r in rows) _DeviceTile(r, relayOn: relay),
        ],
      ),
    );
  }

  static String? _bluetoothProblem(BtState? bt) => switch (bt) {
    BtState.off => 'Bluetooth is off. Devices on the network still work.',
    BtState.unauthorized => 'Allow Bluetooth for TFN Companion in the iOS Settings.',
    BtState.unsupported => 'This device has no Bluetooth LE.',
    _ => null,
  };
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(32),
    child: Text(
      'No devices yet.\n\nPair a device in the iOS Settings > Bluetooth and, on the device, in SETUP > IPHONE: it then '
      'appears here. Or add one that is on your Wi-Fi or VPN by its address.',
      textAlign: TextAlign.center,
    ),
  );
}

class _DeviceTile extends ConsumerWidget {
  const _DeviceTile(this.row, {required this.relayOn});

  final DeviceRow row;
  final bool relayOn;

  String get _state {
    final link = row.link;
    if (link == null) return row.device?.address ?? row.device?.wifi ?? 'Not connected';
    return switch (link.state) {
      PebbleState.relaying => link.appId.isEmpty ? 'Bluetooth connected' : 'Bluetooth connected, ${link.appId} open',
      PebbleState.connected =>
        link.closedReason == null
            ? 'Bluetooth connected, starting'
            : link.closedReason == 'service'
            ? 'Its firmware has no Bluetooth network yet: update it'
            : 'Bluetooth connected, relay stopped (${link.closedReason})',
      PebbleState.connecting => 'Not in Bluetooth range',
      PebbleState.none => relayOn ? 'Bluetooth is off' : 'Bluetooth relay is off',
    };
  }

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    try {
      final device = row.device ?? await ref.read(devicesProvider.notifier).identify(row.link!.id, row.link!.name);
      if (!context.mounted) return;
      await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => DeviceScreen(device.id)));
    } on PebbleException catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final device = row.device;
    final name = device?.name ?? row.link?.name ?? '';
    final near = row.link?.state == PebbleState.relaying;
    return ListTile(
      leading: Icon(near ? Icons.bluetooth_connected : Icons.circle_outlined),
      title: Text(name.isEmpty ? 'Unnamed device' : name),
      subtitle: Text(_state),
      trailing: device == null ? null : const Icon(Icons.chevron_right),
      onTap: device == null && !near ? null : () => _open(context, ref),
    );
  }
}

/// Adds a device by its address; [address] fills the field.
Future<void> showAddDevice(BuildContext context, WidgetRef ref, {String address = ''}) =>
    showDialog<void>(context: context, builder: (_) => _AddDialog(address));

class _AddDialog extends ConsumerStatefulWidget {
  const _AddDialog(this.address);
  final String address;

  @override
  ConsumerState<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends ConsumerState<_AddDialog> {
  late final _text = TextEditingController(text: widget.address);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(devicesProvider.notifier).addAddress(_text.text);
      if (mounted) Navigator.pop(context);
    } on PebbleException catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add device'),
    content: TextField(
      controller: _text,
      autofocus: true,
      autocorrect: false,
      keyboardType: TextInputType.url,
      decoration: InputDecoration(
        labelText: 'Address',
        hintText: '192.168.1.20',
        helperText: 'On your Wi-Fi or VPN. The device shows it in SETUP > WIFI.',
        helperMaxLines: 2,
        errorText: _error,
        errorMaxLines: 3,
      ),
      onSubmitted: (_) => _add(),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: _busy ? null : _add, child: Text(_busy ? 'Looking…' : 'Add')),
    ],
  );
}
