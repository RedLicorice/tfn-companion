import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'device.dart';

/// Where the devices and their web passwords are kept.
abstract class DeviceStore {
  Future<List<Device>> load();
  Future<void> save(List<Device> devices);
  Future<String?> password(String id);

  /// Null deletes it.
  Future<void> setPassword(String id, String? password);
}

/// The devices in the preferences, the passwords in the iOS Keychain (this iPhone only, not in backups).
class PhoneDeviceStore implements DeviceStore {
  static const _key = 'devices';
  final _prefs = SharedPreferencesAsync();
  final _keychain = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  @override
  Future<List<Device>> load() async => [
    for (final s in await _prefs.getStringList(_key) ?? const <String>[])
      Device.fromJson(jsonDecode(s) as Map<String, dynamic>),
  ];

  @override
  Future<void> save(List<Device> devices) => _prefs.setStringList(_key, [for (final d in devices) jsonEncode(d)]);

  @override
  Future<String?> password(String id) => _keychain.read(key: 'password.$id');

  @override
  Future<void> setPassword(String id, String? password) =>
      password == null ? _keychain.delete(key: 'password.$id') : _keychain.write(key: 'password.$id', value: password);
}

final deviceStoreProvider = Provider<DeviceStore>((ref) => PhoneDeviceStore());
