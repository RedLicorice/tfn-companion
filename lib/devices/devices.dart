import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:tfn_link/tfn_link.dart';

import '../api/pebble_api.dart';
import '../link/link_provider.dart';
import 'device.dart';
import 'store.dart';

/// Makes the HTTP client of one connection (a fake in the tests).
final httpClientProvider = Provider<http.Client Function()>((ref) => http.Client.new);

final devicesProvider = AsyncNotifierProvider<DevicesNotifier, List<Device>>(DevicesNotifier.new);

/// The saved devices. A board that starts to relay over Bluetooth is asked who it is and joins the list, or its entry
/// when the app already knows it by address.
class DevicesNotifier extends AsyncNotifier<List<Device>> {
  final _identifying = <String>{};

  DeviceStore get _store => ref.read(deviceStoreProvider);

  @override
  Future<List<Device>> build() async {
    final devices = await ref.watch(deviceStoreProvider).load();
    // After the list is there: identifying a board changes it.
    ref.listen(linkStatusProvider, (_, next) {
      for (final p in next.value?.pebbles ?? const <PebbleStatus>[]) {
        if (p.state == PebbleState.relaying) unawaited(_identify(p));
      }
    }, fireImmediately: true);
    return devices;
  }

  Future<void> _identify(PebbleStatus p) async {
    if (!_identifying.add(p.id)) return;
    PebbleApi? api;
    try {
      final known = await future;
      if (known.any((d) => d.bleId == p.id)) return;
      final port = await ref.read(linkHostApiProvider).proxyPort(p.id);
      api = PebbleApi(Uri.parse('http://127.0.0.1:$port'), client: ref.read(httpClientProvider)());
      final id = await api.identity();
      await _put(id, (d) => d?.copyWith(bleId: p.id) ?? Device(id: id, name: p.name, bleId: p.id));
    } on PebbleException {
      // The next status of this board tries again.
    } on PlatformException {
      // The relay ended meanwhile.
    } finally {
      api?.close();
      _identifying.remove(p.id);
    }
  }

  /// Adds the board at [address], or gives a known board this address. Throws a [PebbleException] when there is none.
  Future<Device> addAddress(String address) async {
    final base = parseAddress(address);
    if (base == null) throw const Unreachable('Type an address like 192.168.1.20 or a VPN name.');
    final api = PebbleApi(base, client: ref.read(httpClientProvider)());
    try {
      final id = await api.identity();
      var name = '';
      try {
        name = (await api.info()).name;
      } on PasswordNeeded {
        // Its own page asks for the password; the name comes with the first answer.
      }
      final typed = base.hasPort && base.port != 80 ? '${base.host}:${base.port}' : base.host;
      return await _put(
        id,
        (d) => (d ?? Device(id: id, name: name.isEmpty ? typed : name)).copyWith(
          name: name.isEmpty ? null : name,
          address: typed,
        ),
      );
    } finally {
      api.close();
    }
  }

  /// Keeps what the board says about itself.
  Future<void> learn(String id, BoardInfo info) async {
    if (!(await future).any((d) => d.id == id)) return;
    await _put(id, (d) => d!.copyWith(name: info.name.isEmpty ? null : info.name, wifi: info.hasWifi ? info.ip : null));
  }

  Future<void> remove(Device device) async {
    final ble = device.bleId;
    if (ble != null) await ref.read(linkHostApiProvider).forget(ble);
    await _store.setPassword(device.id, null);
    await future;
    await _save([
      for (final d in state.requireValue)
        if (d.id != device.id) d,
    ]);
  }

  Future<Device> _put(String id, Device Function(Device? old) change) async {
    await future;
    // Read now, not from the await: another change may have come in between.
    final devices = [...state.requireValue];
    final i = devices.indexWhere((d) => d.id == id);
    final updated = change(i < 0 ? null : devices[i]);
    if (i < 0) {
      devices.add(updated);
    } else if (devices[i] == updated) {
      return updated;
    } else {
      devices[i] = updated;
    }
    await _save(devices);
    return updated;
  }

  Future<void> _save(List<Device> devices) async {
    state = AsyncData(devices);
    await _store.save(devices);
  }
}

/// One row of the device list: a saved device, a Bluetooth board, or both.
typedef DeviceRow = ({Device? device, PebbleStatus? link});

final deviceRowsProvider = Provider<List<DeviceRow>>((ref) {
  final devices = ref.watch(devicesProvider).value ?? const [];
  final links = {for (final p in ref.watch(linkStatusProvider).value?.pebbles ?? const <PebbleStatus>[]) p.id: p};
  return [
    for (final d in devices) (device: d, link: links.remove(d.bleId)),
    for (final p in links.values) (device: null, link: p),
  ];
});

/// The way to a device that works now.
typedef Route = ({PebbleApi api, bool bluetooth});

/// Opens the best way to a device: an address when it answers in time with the right id (Wi-Fi is much faster), else
/// Bluetooth. Asked again when the device, its Bluetooth link or its password change, and by `ref.invalidate`.
final routeProvider = FutureProvider.autoDispose.family<Route, String>((ref, id) async {
  // The learned Wi-Fi address is only read: learning it must not open the route again.
  final wifi = (await ref.read(devicesProvider.future)).where((d) => d.id == id).firstOrNull?.wifi;
  final target = await ref.watch(
    devicesProvider.selectAsync((l) {
      final d = l.where((d) => d.id == id).firstOrNull;
      return (address: d?.address, ble: d?.bleId);
    }),
  );
  final relaying = ref.watch(
    linkStatusProvider.select(
      (s) => s.value?.pebbles.any((p) => p.id == target.ble && p.state == PebbleState.relaying) ?? false,
    ),
  );
  final password = await ref.watch(deviceStoreProvider).password(id);
  final makeClient = ref.watch(httpClientProvider);

  PebbleApi keep(PebbleApi api) {
    if (ref.mounted) {
      ref.onDispose(api.close);
    } else {
      api.close();
    }
    return api;
  }

  final base = await _firstAnswering(id, {?wifi, ?target.address}, makeClient);
  if (base != null) return (api: keep(PebbleApi(base, password: password, client: makeClient())), bluetooth: false);
  if (relaying) {
    final int port;
    try {
      port = await ref.read(linkHostApiProvider).proxyPort(target.ble!);
    } on PlatformException {
      throw const Unreachable('The Bluetooth link just ended. Try again.');
    }
    final api = PebbleApi(Uri.parse('http://127.0.0.1:$port'), password: password, client: makeClient());
    return (api: keep(api), bluetooth: true);
  }
  throw const Unreachable(
    'The device does not answer. Wake it, and check that it is in Bluetooth range or on the network.',
  );
});

/// How long an address may take before Bluetooth is used instead.
const routeLimit = Duration(seconds: 2);

Future<Uri?> _firstAnswering(String id, Set<String> addresses, http.Client Function() makeClient) {
  final done = Completer<Uri?>();
  var left = addresses.length;
  if (left == 0) return Future.value();
  for (final a in addresses) {
    final base = parseAddress(a);
    final api = PebbleApi(base ?? Uri(), client: makeClient());
    api.identity(limit: routeLimit).then<Uri?>((found) => found == id ? base : null, onError: (_) => null).then((
      found,
    ) {
      api.close();
      left--;
      if (done.isCompleted) return;
      if (found != null || left == 0) done.complete(found);
    });
  }
  return done.future;
}

typedef BoardState = ({BoardInfo info, BoardControls controls, bool bluetooth});

/// What a board says about itself: read when its screen opens, on a pull, and when it reports another open app.
final boardProvider = AsyncNotifierProvider.autoDispose.family<BoardNotifier, BoardState, String>(BoardNotifier.new);

class BoardNotifier extends AsyncNotifier<BoardState> {
  BoardNotifier(this.id);
  final String id;

  @override
  Future<BoardState> build() async {
    final route = await ref.watch(routeProvider(id).future);
    // Not to use the value: another open app makes the board be read again.
    final ble = (await ref.read(devicesProvider.future)).where((d) => d.id == id).firstOrNull?.bleId;
    ref.watch(linkStatusProvider.select((s) => s.value?.pebbles.where((p) => p.id == ble).firstOrNull?.appId));
    final info = await route.api.info();
    final controls = await route.api.controls();
    if (ref.mounted) await ref.read(devicesProvider.notifier).learn(id, info);
    return (info: info, controls: controls, bluetooth: route.bluetooth);
  }

  /// Runs a control and shows the levels the board answers with.
  Future<void> run(Future<BoardControls> Function(PebbleApi api) action) async {
    final route = await ref.read(routeProvider(id).future);
    final controls = await action(route.api);
    final now = state.value;
    if (ref.mounted && now != null) {
      state = AsyncData((info: now.info, controls: controls, bluetooth: now.bluetooth));
    }
  }
}

/// The sections of the board's web pages.
final sectionsProvider = FutureProvider.autoDispose.family<List<Section>, String>((ref, id) async {
  final route = await ref.watch(routeProvider(id).future);
  return route.api.sections();
});
