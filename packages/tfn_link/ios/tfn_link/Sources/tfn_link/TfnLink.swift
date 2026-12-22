import Foundation
import TfnCore

/// The pebble link: lives for the whole process, with or without a Flutter engine, so background relaunches
/// (Bluetooth state restoration) relay without any UI.
public final class TfnLink {
  public static let shared = TfnLink()

  /// Every link event runs on this queue.
  let queue = DispatchQueue(label: "io.github.redlicorice.tfncompanion.link")

  private var active = false

  private init() {}

  /// Starts the link. Call once at launch, before the UI; later calls do nothing.
  public func activate() {
    queue.sync {
      guard !active else { return }
      active = true
    }
  }

  var status: LinkStatus {
    LinkStatus(
      bt: .unknown, pebble: PebbleState.none, closedReason: nil, wifiIp: false, appId: "", bytesIn: 0,
      bytesOut: 0, live: false)
  }

  var settings: LinkSettings {
    LinkSettings(relayEnabled: true, internet: true, lan: true, vpn: true, vpnPrefixes: "", stayLive: false)
  }
}
