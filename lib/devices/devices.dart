import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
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

/// Fires when the way to a device may have changed: another network, or the app is back from the background (iOS may
/// have moved it to another network and closed its sockets).
final networkEventsProvider = Provider<Stream<void>>((ref) {
  final events = StreamController<void>.broadcast();
  final network = Connectivity().onConnectivityChanged.listen((_) => events.add(null));
  final app = AppLifecycleListener(onResume: () => events.add(null));
  ref.onDispose(() {
    network.cancel();
    app.dispose();
    events.close();
  });
  return events.stream;
});

/// The saved devices. A board that starts to relay over Bluetooth is asked who it is and joins the list, or its entry
/// when the app already knows it by address.
class DevicesNotifier extends AsyncNotifier<List<Device>> {
  /// A board starts its web server just after its relay: one more try after this long, then only on a tap.
  static Duration retryAfter = const Duration(seconds: 3);

  /// The Bluetooth boards that relay now, so that only the change to it asks who they are.
  var _relaying = <String>{};

  DeviceStore get _store => ref.read(deviceStoreProvider);

  @override
  Future<List<Device>> build() async {
    final devices = await ref.watch(deviceStoreProvider).load();
    // After the list is there: identifying a board changes it.
    ref.listen(linkStatusProvider, (_, next) {
      final now = {
        for (final p in next.value?.pebbles ?? const <PebbleStatus>[])
          if (p.state == PebbleState.relaying) p.id: p.name,
      };
      final started = now.keys.toSet().difference(_relaying);
      _relaying = now.keys.toSet();
      for (final ble in started) {
        unawaited(_identifyNew(ble, now[ble]!));
      }
    }, fireImmediately: true);
    return devices;
  }

  Future<void> _identifyNew(String ble, String name) async {
    if ((await future).any((d) => d.bleId == ble)) return;
    try {
      await identify(ble, name);
    } on PebbleException {
      final again = Completer<void>();
      final timer = Timer(retryAfter, again.complete);
      ref.onDispose(timer.cancel);
      await again.future;
      if (!ref.mounted || !_relaying.contains(ble)) return;
      try {
        await identify(ble, name);
      } on PebbleException {
        // The list shows it as not identified; a tap asks again.
      }
    }
  }

  /// Asks the relaying board [ble] who it is and saves it. Throws a [PebbleException] when it does not say.
  Future<Device> identify(String ble, String name) async {
    final int port;
    try {
      port = await ref.read(linkHostApiProvider).proxyPort(ble);
    } on PlatformException {
      throw const Unreachable('The Bluetooth link just ended. Try again.');
    }
    final api = PebbleApi(Uri.parse('http://127.0.0.1:$port'), client: ref.read(httpClientProvider)());
    try {
      final id = await api.identity();
      return await _put(id, (d) => d?.copyWith(bleId: ble) ?? Device(id: id, name: name, bleId: ble));
    } finally {
      api.close();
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
      } on PebbleException {
        // It needs its password, or is slow: the name comes with the first answer on its own page.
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
/// Bluetooth. Asked again by `ref.invalidate` (a pull, a failed request), when the device's address or password
/// change, and when a network event finds that the current way no longer leads to this device.
final routeProvider = FutureProvider.autoDispose.family<Route, String>((ref, id) async {
  // The learned Wi-Fi address is only read: learning it must not open the route again.
  final wifi = (await ref.read(devicesProvider.future)).where((d) => d.id == id).firstOrNull?.wifi;
  final target = await ref.watch(
    devicesProvider.selectAsync((l) {
      final d = l.where((d) => d.id == id).firstOrNull;
      return (address: d?.address, ble: d?.bleId);
    }),
  );
  final password = await ref.watch(deviceStoreProvider).password(id);
  final makeClient = ref.watch(httpClientProvider);

  Route open(Uri base, {required bool bluetooth}) {
    final api = PebbleApi(
      base,
      password: password,
      client: makeClient(),
      timeout: bluetooth ? bluetoothTimeout : networkTimeout,
    );
    if (!ref.mounted) {
      api.close();
      return (api: api, bluetooth: bluetooth);
    }
    final events = ref.watch(networkEventsProvider).listen((_) async {
      // The board answers one request at a time: it would seem gone in the middle of a transfer, and closing the way
      // would end it. The transfer itself tells whether the way still works.
      if (api.running > 0) return;
      final limit = bluetooth ? bluetoothTimeout : routeLimit;
      if (await _leadsTo(id, base, makeClient, limit: limit) || !ref.mounted || api.running > 0) return;
      ref.invalidateSelf();
    });
    ref.onDispose(() {
      events.cancel();
      api.close();
    });
    return (api: api, bluetooth: bluetooth);
  }

  final base = await _firstAnswering(id, {?wifi, ?target.address}, makeClient);
  if (base != null) return open(base, bluetooth: false);

  // Only now: a device on the network must not notice Bluetooth coming and going.
  final relaying = ref.watch(
    linkStatusProvider.select(
      (s) => s.value?.pebbles.any((p) => p.id == target.ble && p.state == PebbleState.relaying) ?? false,
    ),
  );
  if (relaying) {
    final int port;
    try {
      port = await ref.read(linkHostApiProvider).proxyPort(target.ble!);
    } on PlatformException {
      throw const Unreachable('The Bluetooth link just ended. Try again.');
    }
    final proxy = Uri.parse('http://127.0.0.1:$port');
    if (await _leadsTo(id, proxy, makeClient, limit: bluetoothTimeout)) return open(proxy, bluetooth: true);
  }
  throw const Unreachable(
    'The device does not answer. Wake it, and check that it is in Bluetooth range or on the network.',
  );
});

/// Whether the device [id] answers at [base]. Asked without the password.
Future<bool> _leadsTo(String id, Uri base, http.Client Function() makeClient, {Duration limit = routeLimit}) async {
  final api = PebbleApi(base, client: makeClient());
  try {
    return await api.identity(limit: limit) == id;
  } on PebbleException {
    return false;
  } finally {
    api.close();
  }
}

/// Runs [action]; when the device does not answer, the next request looks for another way to it.
Future<T> onRoute<T>(Ref ref, String id, Future<T> Function(PebbleApi api) action) async {
  final route = await ref.read(routeProvider(id).future);
  route.api.running++;
  try {
    return await action(route.api);
  } on Unreachable {
    if (ref.mounted) ref.invalidate(routeProvider(id));
    rethrow;
  } finally {
    route.api.running--;
  }
}

/// What a screen asks a device to do: `ref.read(callProvider(id))((api) => ...)`.
typedef DeviceCall = Future<T> Function<T>(Future<T> Function(PebbleApi api) action);

/// Lives on while a transfer runs that no widget watches. The way itself stays open as long as the screen of the device
/// shows something from it.
final callProvider = Provider.family<DeviceCall, String>(
  (ref, id) =>
      <T>(action) => onRoute(ref, id, action),
);

/// How long an answer may take. Over Bluetooth a sleeping device first has to wake its link: seconds for each packet.
const networkTimeout = Duration(seconds: 15);
const bluetoothTimeout = Duration(seconds: 30);

/// How long an address may take before Bluetooth is used instead.
const routeLimit = Duration(seconds: 2);

Future<Uri?> _firstAnswering(String id, Set<String> addresses, http.Client Function() makeClient) {
  final done = Completer<Uri?>();
  final bases = [for (final a in addresses) ?parseAddress(a)];
  var left = bases.length;
  if (left == 0) return Future.value();
  for (final base in bases) {
    unawaited(
      _leadsTo(id, base, makeClient).then((right) {
        left--;
        if (done.isCompleted) return;
        if (right || left == 0) done.complete(right ? base : null);
      }),
    );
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
    final controls = await onRoute(ref, id, action);
    final now = state.value;
    if (ref.mounted && now != null) {
      state = AsyncData((info: now.info, controls: controls, bluetooth: now.bluetooth));
    }
  }
}

/// The functions that the firmware of the board has: its own menu.
final sectionsProvider = FutureProvider.autoDispose.family<List<Section>, String>((ref, id) async {
  final route = await ref.watch(routeProvider(id).future);
  return route.api.sections();
});
