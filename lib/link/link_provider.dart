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

/// The current link status: each pushed change, and the native snapshot unless a change came first. Events are
/// listened to before the snapshot is asked for, so none is lost in between.
final linkStatusProvider = StreamProvider<LinkStatus>((ref) {
  final out = StreamController<LinkStatus>();
  var pushed = false;
  final sub = ref.watch(linkEventsProvider).listen((s) {
    pushed = true;
    out.add(s);
  });
  ref
      .watch(linkHostApiProvider)
      .status()
      .then(
        (s) {
          if (!pushed && !out.isClosed) out.add(s);
        },
        onError: (Object e, StackTrace st) {
          if (!out.isClosed) out.addError(e, st);
        },
      );
  ref.onDispose(() {
    sub.cancel();
    out.close();
  });
  return out.stream;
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
