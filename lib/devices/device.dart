import 'package:flutter/foundation.dart';

/// A TFN OS board the app knows. The board's own id ties together its Bluetooth link and its addresses.
@immutable
class Device {
  const Device({required this.id, required this.name, this.address, this.wifi, this.bleId});

  factory Device.fromJson(Map<String, dynamic> j) => Device(
    id: j['id'] as String,
    name: j['name'] as String,
    address: j['address'] as String?,
    wifi: j['wifi'] as String?,
    bleId: j['ble'] as String?,
  );

  final String id;
  final String name;

  /// What the user typed: `host[:port]`, for example its VPN address.
  final String? address;

  /// The Wi-Fi address the board last reported.
  final String? wifi;

  /// iOS's identifier of its Bluetooth peripheral.
  final String? bleId;

  Device copyWith({String? name, String? address, String? wifi, String? bleId}) => Device(
    id: id,
    name: name ?? this.name,
    address: address ?? this.address,
    wifi: wifi ?? this.wifi,
    bleId: bleId ?? this.bleId,
  );

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'address': ?address, 'wifi': ?wifi, 'ble': ?bleId};

  @override
  bool operator ==(Object other) =>
      other is Device &&
      (other.id, other.name, other.address, other.wifi, other.bleId) == (id, name, address, wifi, bleId);

  @override
  int get hashCode => Object.hash(id, name, address, wifi, bleId);
}

/// The base URI of what the user typed ("192.168.1.20", "board.example:8080", "http://..."), null when it is none.
Uri? parseAddress(String text) {
  final t = text.trim();
  if (t.isEmpty || t.contains(RegExp(r'\s'))) return null;
  final uri = Uri.tryParse(t.contains('://') ? t : 'http://$t');
  if (uri == null || uri.host.isEmpty || uri.scheme != 'http') return null;
  return Uri(scheme: 'http', host: uri.host, port: uri.port);
}
