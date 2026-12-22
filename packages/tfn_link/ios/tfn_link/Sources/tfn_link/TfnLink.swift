import Foundation

/// The pebble link: lives for the whole process, with or without a Flutter engine, so background relaunches
/// (Bluetooth state restoration) relay without any UI.
public final class TfnLink {
  public static let shared = TfnLink()

  /// Every link event runs on this queue.
  let queue = DispatchQueue(label: "io.github.redlicorice.tfncompanion.link")

  private var central: Central?
  private var current = LinkStatus(
    bt: .unknown, pebble: PebbleState.none, closedReason: nil, wifiIp: false, appId: "", bytesIn: 0, bytesOut: 0,
    live: false)

  private init() {}

  /// Starts the link. Call once at launch, before the UI; later calls do nothing.
  public func activate() {
    queue.sync {
      guard central == nil else { return }
      let central = Central(queue: queue, defaults: .standard) { try GoRelay(events: $0) }
      central.delegate = self
      self.central = central
      central.start(enabled: true)
    }
  }

  var status: LinkStatus { queue.sync { current } }

  var settings: LinkSettings {
    LinkSettings(relayEnabled: true, internet: true, lan: true, vpn: true, vpnPrefixes: "", stayLive: false)
  }
}

extension TfnLink: CentralDelegate {
  func central(bt: BtState) { current.bt = bt }

  func central(pebble: PebbleState) {
    current.pebble = pebble
    if pebble == .relaying { current.closedReason = nil }
  }

  func central(wifiIP: Bool, appID: String) {
    current.wifiIp = wifiIP
    current.appId = appID
  }

  func centralClosed(reason: String) { current.closedReason = reason }

  func centralTraffic() {
    guard let session = central?.session else { return }
    current.bytesIn = Int64(session.bytesIn)
    current.bytesOut = Int64(session.bytesOut)
  }

  func centralEvent() {}
}
