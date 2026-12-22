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

/// How far the app got with the pebble.
enum PebbleState { none, connecting, connected, relaying }

class LinkStatus {
  LinkStatus({
    required this.bt,
    required this.pebble,
    this.closedReason,
    required this.wifiIp,
    required this.appId,
    required this.bytesIn,
    required this.bytesOut,
    required this.live,
  });

  BtState bt;
  PebbleState pebble;

  /// Why the last relay ended ("bye", "version", "protocol", "stopped"), if it did.
  String? closedReason;

  /// The pebble's Wi-Fi has an IP (from its STATE frame).
  bool wifiIp;

  /// The app open on the pebble, "" for none.
  String appId;
  int bytesIn;
  int bytesOut;

  /// The silent audio session keeps the app awake.
  bool live;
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

  /// A 127.0.0.1 port reaching the pebble's web server. Fails with code "no_relay" unless relaying.
  int proxyPort();
}

@FlutterApi()
abstract class LinkEventsApi {
  void onStatus(LinkStatus status);
}
