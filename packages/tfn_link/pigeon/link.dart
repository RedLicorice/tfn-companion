import 'package:pigeon/pigeon.dart';

// The link between the Flutter UI and the native relay. After editing, run
//   dart run pigeon --input pigeon/link.dart

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'tfn_link',
    dartOut: 'lib/src/messages.g.dart',
    swiftOut: 'ios/tfn_link/Sources/tfn_link/Messages.g.swift',
  ),
)
/// Bluetooth on the iPhone.
enum BtState { unknown, off, unauthorized, unsupported, on }

/// How far the app got with a board. none: known, but Bluetooth or the relay is off.
enum PebbleState { none, connecting, connected, relaying }

/// One board connected (or known) over Bluetooth.
class PebbleStatus {
  PebbleStatus({
    required this.id,
    required this.name,
    required this.state,
    this.closedReason,
    required this.wifiIp,
    required this.appId,
    required this.bytesIn,
    required this.bytesOut,
  });

  /// iOS's identifier of the Bluetooth peripheral.
  String id;

  /// The Bluetooth name, "" when unknown.
  String name;
  PebbleState state;

  /// Why the last relay ended ("bye", "version", "protocol", "stopped") or did not start ("subscribe", "service").
  String? closedReason;

  /// The board's Wi-Fi has an IP (from its STATE frame).
  bool wifiIp;

  /// The app open on the board, "" for none.
  String appId;
  int bytesIn;
  int bytesOut;
}

class LinkStatus {
  LinkStatus({required this.bt, required this.live, required this.pebbles});

  BtState bt;

  /// The silent audio session keeps the app awake.
  bool live;
  List<PebbleStatus> pebbles;
}

class LinkSettings {
  LinkSettings({
    required this.relayEnabled,
    required this.internet,
    required this.lan,
    required this.vpn,
    required this.vpnPrefixes,
    required this.stayLive,
  });

  bool relayEnabled;
  bool internet;
  bool lan;
  bool vpn;

  /// Extra VPN prefixes, comma-separated CIDRs.
  String vpnPrefixes;
  bool stayLive;
}

@HostApi()
abstract class LinkHostApi {
  LinkStatus status();
  LinkSettings settings();

  /// Fails with code "vpn_prefixes" when a prefix is not a CIDR; nothing changes then.
  void setSettings(LinkSettings settings);

  /// A 127.0.0.1 port reaching the web server of pebble [id]. Fails with code "no_relay" unless relaying.
  int proxyPort(String id);

  /// Stops looking for pebble [id]. It comes back when iOS connects to it again.
  void forget(String id);

  /// Encodes the WAV file at [wav] (24 kHz mono, as a board makes them) as a new MP3 file at [mp3].
  @TaskQueue(type: TaskQueueType.serialBackgroundThread)
  void wavToMp3(String wav, String mp3);
}

@FlutterApi()
abstract class LinkEventsApi {
  void onStatus(LinkStatus status);
}
