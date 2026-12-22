import Foundation
import UIKit

/// The pebble link: lives for the whole process, with or without a Flutter engine, so background relaunches
/// (Bluetooth state restoration) relay without any UI.
public final class TfnLink {
  public static let shared = TfnLink()

  /// Every link event runs on this queue.
  let queue = DispatchQueue(label: "io.github.redlicorice.tfncompanion.link")

  private var central: Central?
  private var store: SettingsStore!
  private lazy var hub = StatusHub(queue: queue)
  private lazy var live = Live(queue: queue)
  private let grace = BackgroundGrace()
  private var foreground: NSObjectProtocol?

  private init() {}

  /// Starts the link. Call once at launch, before the UI; later calls do nothing.
  public func activate() {
    let first: Bool = queue.sync {
      guard central == nil else { return false }
      store = SettingsStore(defaults: .standard)
      let central = Central(queue: queue, defaults: .standard) { try GoRelay(events: $0) }
      central.delegate = self
      central.session.settings = store.value
      self.central = central
      central.start(enabled: store.value.relayEnabled)
      return true
    }
    guard first else { return }
    // Stay live may only start in the foreground: retry each time the app comes forward.
    foreground = NotificationCenter.default.addObserver(
      forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil
    ) { [weak self] _ in
      guard let self else { return }
      self.queue.async { self.updateLive() }
    }
  }

  // MARK: For the plugin (any thread)

  var status: LinkStatus { queue.sync { hub.status } }

  var settings: LinkSettings { queue.sync { store.value.pigeon } }

  func save(_ settings: LinkSettings) throws {
    try queue.sync {
      let s = StoredSettings(settings)
      try store.save(s)
      central?.session.settings = s
      central?.setEnabled(s.relayEnabled)
      updateLive()
    }
  }

  func proxyPort() throws -> Int {
    try queue.sync {
      guard let central else { throw SessionError.noRelay }
      return try central.session.proxyPort()
    }
  }

  /// Status updates go to sink (called on the link queue) until `detach`.
  func attach(_ sink: @escaping (LinkStatus) -> Void) { queue.sync { hub.sink = sink } }

  func detach() { queue.sync { hub.sink = nil } }

  // MARK: Private

  /// Stay live while a pebble is known (also while it reconnects: iOS would refuse to restart the audio from the
  /// background) and the user asked for it or MINERVA is open.
  static func liveWanted(pebble: PebbleState, appId: String, stayLive: Bool) -> Bool {
    pebble != .none && (stayLive || appId == "MINERVA")
  }

  private func updateLive() {
    let s = hub.status
    let running = live.set(wanted: Self.liveWanted(pebble: s.pebble, appId: s.appId, stayLive: store.value.stayLive))
    hub.update { $0.live = running }
  }
}

extension TfnLink: CentralDelegate {
  func central(bt: BtState) { hub.update { $0.bt = bt } }

  func central(pebble: PebbleState) {
    hub.update {
      $0.pebble = pebble
      if pebble == .relaying { $0.closedReason = nil }
      if pebble == .none { $0.appId = "" }
    }
    updateLive()
  }

  func central(wifiIP: Bool, appID: String) {
    hub.update {
      $0.wifiIp = wifiIP
      $0.appId = appID
    }
    updateLive()
  }

  func centralClosed(reason: String) { hub.update { $0.closedReason = reason } }

  func centralTraffic() {
    guard let session = central?.session else { return }
    hub.counters(bytesIn: session.bytesIn, bytesOut: session.bytesOut)
  }

  func centralEvent() {
    DispatchQueue.main.async { [grace] in grace.touch() }
  }
}
