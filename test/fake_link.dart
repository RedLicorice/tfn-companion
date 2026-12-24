import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:tfn_link/tfn_link.dart';
import 'package:tfncompanion/link/link_provider.dart';

const bleId = '11111111-2222-3333-4444-555555555555';

PebbleStatus pebble({
  String id = bleId,
  String name = 'TFN TEST',
  PebbleState state = PebbleState.relaying,
  String? closedReason,
  bool wifiIp = false,
  String appId = '',
  int bytesIn = 0,
  int bytesOut = 0,
}) => PebbleStatus(
  id: id,
  name: name,
  state: state,
  closedReason: closedReason,
  wifiIp: wifiIp,
  appId: appId,
  bytesIn: bytesIn,
  bytesOut: bytesOut,
);

LinkStatus linkStatus({BtState bt = BtState.on, bool live = false, List<PebbleStatus> pebbles = const []}) =>
    LinkStatus(bt: bt, live: live, pebbles: pebbles);

LinkSettings defaultSettings() =>
    LinkSettings(relayEnabled: true, internet: true, lan: true, vpn: true, vpnPrefixes: '', stayLive: false);

/// The native link as the tests want it.
class FakeLinkHostApi implements LinkHostApi {
  FakeLinkHostApi({LinkStatus? initial, LinkSettings? settings})
    : current = initial ?? linkStatus(),
      stored = settings ?? defaultSettings();

  LinkStatus current;
  LinkSettings stored;
  final List<LinkSettings> saved = [];

  /// The proxy port of each relaying pebble.
  final Map<String, int> ports = {};
  final List<String> forgotten = [];
  final List<(String, String)> encoded = [];

  /// When set, setSettings fails with this error code.
  String? failWith;

  /// When set, status() answers only when this completes.
  Completer<void>? statusGate;

  @override
  Future<LinkStatus> status() async {
    final snapshot = current;
    await statusGate?.future;
    return snapshot;
  }

  @override
  Future<LinkSettings> settings() async => stored;

  @override
  Future<void> setSettings(LinkSettings settings) async {
    if (failWith != null) {
      throw PlatformException(code: failWith!, message: 'x is not an IPv4 prefix like 10.8.0.0/24');
    }
    saved.add(settings);
    stored = settings;
  }

  @override
  Future<int> proxyPort(String id) async => ports[id] ?? (throw PlatformException(code: 'no_relay'));

  @override
  Future<void> forget(String id) async => forgotten.add(id);

  @override
  Future<void> wavToMp3(String wav, String mp3) async {
    if (failWith != null) throw PlatformException(code: failWith!);
    File(mp3).writeAsStringSync('mp3 of ${File(wav).readAsStringSync()}');
    encoded.add((wav, mp3));
  }

  @override
  // ignore: non_constant_identifier_names
  BinaryMessenger? get pigeonVar_binaryMessenger => null;

  @override
  // ignore: non_constant_identifier_names
  String get pigeonVar_messageChannelSuffix => '';
}

/// Provider overrides wiring the fake and a status stream the test controls.
List<Override> fakeLink(FakeLinkHostApi api, StreamController<LinkStatus> events) => [
  linkHostApiProvider.overrideWithValue(api),
  linkEventsProvider.overrideWithValue(events.stream),
];
