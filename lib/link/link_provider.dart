import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:tfn_link/tfn_link.dart';

/// The native link's host API.
final linkHostApiProvider = Provider<LinkHostApi>((ref) => LinkHostApi());

/// Status events pushed by the native link.
final linkEventsProvider = Provider<Stream<LinkStatus>>((ref) {
  final events = _LinkEvents();
  LinkEventsApi.setUp(events);
  ref.onDispose(() {
    LinkEventsApi.setUp(null);
    events.controller.close();
  });
  return events.controller.stream;
});

class _LinkEvents implements LinkEventsApi {
  final controller = StreamController<LinkStatus>.broadcast();

  @override
  void onStatus(LinkStatus status) => controller.add(status);
}

/// The current link status: the native snapshot, then each pushed change.
final linkStatusProvider = StreamProvider<LinkStatus>((ref) async* {
  final events = ref.watch(linkEventsProvider);
  yield await ref.watch(linkHostApiProvider).status();
  yield* events;
});

final linkSettingsProvider = AsyncNotifierProvider<LinkSettingsNotifier, LinkSettings>(LinkSettingsNotifier.new);

class LinkSettingsNotifier extends AsyncNotifier<LinkSettings> {
  @override
  Future<LinkSettings> build() => ref.watch(linkHostApiProvider).settings();

  /// Saves s; returns the native error message when the settings were refused (nothing changes then).
  Future<String?> save(LinkSettings s) async {
    try {
      await ref.read(linkHostApiProvider).setSettings(s);
    } on PlatformException catch (e) {
      return e.message ?? e.code;
    }
    state = AsyncData(s);
    return null;
  }
}

extension LinkSettingsCopy on LinkSettings {
  LinkSettings copyWith({
    bool? relayEnabled,
    bool? internet,
    bool? lan,
    bool? vpn,
    String? vpnPrefixes,
    bool? stayLive,
  }) => LinkSettings(
    relayEnabled: relayEnabled ?? this.relayEnabled,
    internet: internet ?? this.internet,
    lan: lan ?? this.lan,
    vpn: vpn ?? this.vpn,
    vpnPrefixes: vpnPrefixes ?? this.vpnPrefixes,
    stayLive: stayLive ?? this.stayLive,
  );
}
