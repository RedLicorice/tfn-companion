import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tfn_link/tfn_link.dart';
import 'package:tfncompanion/api/pebble_api.dart';
import 'package:tfncompanion/devices/device.dart';
import 'package:tfncompanion/devices/devices.dart';
import 'package:tfncompanion/devices/store.dart';

import '../api/recorded.dart';
import '../fake_link.dart';
import 'fake_boards.dart';

void main() {
  late FakeNetwork network;
  late FakeLinkHostApi link;
  late MemoryStore store;
  late StreamController<LinkStatus> events;
  late StreamController<void> changes;

  setUp(() {
    changes = StreamController<void>.broadcast();
    network = FakeNetwork();
    link = FakeLinkHostApi();
    store = MemoryStore();
    events = StreamController<LinkStatus>.broadcast();
  });
  tearDown(() {
    events.close();
    changes.close();
  });

  Future<ProviderContainer> start() async {
    final c = ProviderContainer.test(
      retry: (_, _) => null,
      overrides: [
        ...fakeLink(link, events),
        deviceStoreProvider.overrideWithValue(store),
        httpClientProvider.overrideWithValue(network.client),
        networkEventsProvider.overrideWithValue(changes.stream),
      ],
    );
    c.listen(deviceRowsProvider, (_, _) {});
    await c.read(devicesProvider.future);
    await pumpEventQueue();
    return c;
  }

  Future<Route> route(ProviderContainer c, [String id = boardId]) {
    c.listen(routeProvider(id), (_, _) {});
    return c.read(routeProvider(id).future);
  }

  void relay(FakeBoard board, {String id = bleId, int port = 5001}) {
    link.ports[id] = port;
    network.boards['127.0.0.1:$port'] = board;
  }

  test('addresses', () {
    expect(parseAddress(' 192.0.2.10 ').toString(), 'http://192.0.2.10');
    expect(parseAddress('board.example:8080').toString(), 'http://board.example:8080');
    expect(parseAddress('http://board.example/apps').toString(), 'http://board.example');
    expect([parseAddress(''), parseAddress('two words'), parseAddress('ftp://x')], [null, null, null]);
  });

  test('two boards over Bluetooth become two devices', () async {
    final c = await start();
    const second = '99999999-2222-3333-4444-555555555555';
    relay(FakeBoard());
    relay(
      FakeBoard(id: 'ffff000000000001', name: 'KITCHEN'),
      id: second,
      port: 5002,
    );
    events.add(
      linkStatus(
        pebbles: [
          pebble(),
          pebble(id: second, name: 'KITCHEN'),
        ],
      ),
    );
    await pumpEventQueue();
    expect(store.devices.map((d) => (d.id, d.name, d.bleId)).toSet(), {
      (boardId, 'TFN TEST', bleId),
      ('ffff000000000001', 'KITCHEN', second),
    });
    expect(c.read(deviceRowsProvider), hasLength(2));
  });

  test('a board known by its address and then met over Bluetooth stays one device', () async {
    network.boards['100.64.0.9'] = FakeBoard();
    final c = await start();
    await c.read(devicesProvider.notifier).addAddress('100.64.0.9');
    relay(FakeBoard());
    events.add(linkStatus(pebbles: [pebble()]));
    await pumpEventQueue();
    expect(store.devices, [const Device(id: boardId, name: 'TFN TEST', address: '100.64.0.9', bleId: bleId)]);
    final row = c.read(deviceRowsProvider).single;
    expect((row.device?.id, row.link?.id), (boardId, bleId));
  });

  test('a board that still connects shows up before it is identified', () async {
    final c = await start();
    events.add(linkStatus(pebbles: [pebble(state: PebbleState.connecting)]));
    await pumpEventQueue();
    final row = c.read(deviceRowsProvider).single;
    expect((row.device, row.link?.state), (null, PebbleState.connecting));
  });

  test('adding: nothing there, not a board, a bad address, a board with a password', () async {
    final c = await start();
    final devices = c.read(devicesProvider.notifier);
    await expectLater(devices.addAddress('192.0.2.99'), throwsA(isA<Unreachable>()));
    await expectLater(devices.addAddress('two words'), throwsA(isA<Unreachable>()));
    network.boards['192.0.2.10'] = FakeBoard(password: 'secret');
    final d = await devices.addAddress('192.0.2.10');
    expect((d.id, d.name), (boardId, '192.0.2.10'));
  });

  test('prefers the network, then Bluetooth', () async {
    store.devices = [const Device(id: boardId, name: 'T', wifi: '192.0.2.10', bleId: bleId)];
    final onWifi = network.boards['192.0.2.10'] = FakeBoard();
    relay(FakeBoard());
    link.current = linkStatus(pebbles: [pebble()]);
    final c = await start();
    expect((await route(c)).bluetooth, isFalse);

    onWifi.asleep = true;
    c.invalidate(routeProvider(boardId));
    final r = await route(c);
    expect(r.bluetooth, isTrue);
    expect(r.api.base.toString(), 'http://127.0.0.1:5001');
  });

  test('the password never goes to another machine on the old address', () async {
    store
      ..devices = [const Device(id: boardId, name: 'T', wifi: '192.0.2.10')]
      ..passwords[boardId] = 'secret';
    final stranger = network.boards['192.0.2.10'] = FakeBoard(id: 'ffff000000000001');
    final c = await start();
    await expectLater(route(c), throwsA(isA<Unreachable>()));
    expect(stranger.requests.where((r) => r.headers.containsKey('Authorization')), isEmpty);
  });

  test('the network changes and the address now is another machine: the password stays here', () async {
    store
      ..devices = [const Device(id: boardId, name: 'T', wifi: '192.0.2.10', bleId: bleId)]
      ..passwords[boardId] = 'secret';
    network.boards['192.0.2.10'] = FakeBoard(password: 'secret');
    relay(FakeBoard(password: 'secret'));
    link.current = linkStatus(pebbles: [pebble()]);
    final c = await start();
    expect((await route(c)).bluetooth, isFalse);
    final stranger = network.boards['192.0.2.10'] = FakeBoard(id: 'ffff000000000001');
    changes.add(null);
    await pumpEventQueue();
    expect((await c.read(routeProvider(boardId).future)).bluetooth, isTrue);
    expect(stranger.requests.where((r) => r.headers.containsKey('Authorization')), isEmpty);
  });

  test('a network event keeps a route that still works', () async {
    store.devices = [const Device(id: boardId, name: 'T', wifi: '192.0.2.10')];
    network.boards['192.0.2.10'] = FakeBoard();
    final c = await start();
    final before = await route(c);
    changes.add(null);
    await pumpEventQueue();
    expect(identical((await c.read(routeProvider(boardId).future)).api, before.api), isTrue);
  });

  test('Bluetooth coming and going does not disturb a device on the network', () async {
    store.devices = [const Device(id: boardId, name: 'T', wifi: '192.0.2.10', bleId: bleId)];
    network.boards['192.0.2.10'] = FakeBoard();
    relay(FakeBoard());
    link.current = linkStatus(pebbles: [pebble()]);
    final c = await start();
    final before = await route(c);
    events.add(linkStatus(pebbles: [pebble(state: PebbleState.connecting)]));
    await pumpEventQueue();
    expect(identical((await c.read(routeProvider(boardId).future)).api, before.api), isTrue);
  });

  test('a failed control looks for another way', () async {
    store.devices = [const Device(id: boardId, name: 'T', wifi: '192.0.2.10', bleId: bleId)];
    network.boards['192.0.2.10'] = FakeBoard();
    relay(FakeBoard());
    link.current = linkStatus(pebbles: [pebble()]);
    final c = await start();
    c.listen(boardProvider(boardId), (_, _) {});
    expect((await c.read(boardProvider(boardId).future)).bluetooth, isFalse);
    network.boards.remove('192.0.2.10');
    await expectLater(
      c.read(boardProvider(boardId).notifier).run((api) => api.setVolume(1)),
      throwsA(isA<Unreachable>()),
    );
    expect((await c.read(boardProvider(boardId).future)).bluetooth, isTrue);
  });

  test('a Bluetooth link that leads to another board is not used', () async {
    store
      ..devices = [const Device(id: boardId, name: 'T', bleId: bleId)]
      ..passwords[boardId] = 'secret';
    final other = FakeBoard(id: 'ffff000000000001');
    relay(other);
    link.current = linkStatus(pebbles: [pebble()]);
    final c = await start();
    await expectLater(route(c), throwsA(isA<Unreachable>()));
    expect(other.requests.where((r) => r.headers.containsKey('Authorization')), isEmpty);
  });

  test('a board that does not say who it is is asked twice, not for ever', () async {
    final c = await start();
    final silent = FakeBoard(id: '');
    relay(silent);
    DevicesNotifier.retryAfter = Duration.zero;
    for (var i = 0; i < 10; i++) {
      events.add(linkStatus(pebbles: [pebble(bytesIn: i)]));
      await pumpEventQueue();
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(silent.requests, hasLength(2));
    expect(c.read(deviceRowsProvider).single.device, isNull);
  });

  test('uses the saved password', () async {
    store
      ..devices = [const Device(id: boardId, name: 'T', address: '192.0.2.10')]
      ..passwords[boardId] = 'secret';
    network.boards['192.0.2.10'] = FakeBoard(password: 'secret');
    final c = await start();
    expect((await (await route(c)).api.info()).name, 'TFN TEST');
  });

  test('learns the name and the Wi-Fi address', () async {
    store.devices = [const Device(id: boardId, name: 'old', bleId: bleId)];
    final c = await start();
    final info = await PebbleApi(Uri.parse('http://x'), client: (network..boards['x'] = FakeBoard()).client()).info();
    await c.read(devicesProvider.notifier).learn(boardId, info);
    expect((store.devices.single.name, store.devices.single.wifi), ('TFN TEST', '192.0.2.10'));
  });

  test('removing forgets the Bluetooth link and the password', () async {
    store
      ..devices = [const Device(id: boardId, name: 'T', bleId: bleId)]
      ..passwords[boardId] = 'secret';
    final c = await start();
    await c.read(devicesProvider.notifier).remove(store.devices.single);
    expect(store.devices, isEmpty);
    expect(store.passwords, isEmpty);
    expect(link.forgotten, [bleId]);
  });

  test('a network event in the middle of a transfer leaves the way alone', () async {
    store.devices = [const Device(id: boardId, name: 'TFN TEST', wifi: '192.0.2.10')];
    final board = network.boards['192.0.2.10'] = FakeBoard();
    final c = await start();
    final way = await route(c);
    final transfer = Completer<void>();
    final done = c.read(callProvider(boardId))((api) => transfer.future);
    await pumpEventQueue();
    final before = board.requests.length;
    network.boards.clear();
    changes.add(null);
    await pumpEventQueue();
    expect(board.requests, hasLength(before));
    expect((await route(c)).api, same(way.api));
    transfer.complete();
    await done;
    changes.add(null);
    await pumpEventQueue();
    await expectLater(route(c), throwsA(anything), reason: 'after it, the check runs again');
  });
}
