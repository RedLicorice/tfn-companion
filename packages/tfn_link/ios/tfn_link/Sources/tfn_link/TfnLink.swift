import Foundation
import UIKit

/// The links to the boards: lives for the whole process, with or without a Flutter engine, so background relaunches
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
  private var screen: [NSObjectProtocol] = []

  private init() {}

  /// Starts the link. Call once at launch, before the UI; later calls do nothing.
  public func activate() {
    let first: Bool = queue.sync {
      guard central == nil else { return false }
      store = SettingsStore(defaults: .standard)
      let central = Central(queue: queue, defaults: .standard) { try GoRelay(events: $0) }
      central.delegate = self
      central.settings = store.value
      self.central = central
      central.start(enabled: store.value.relayEnabled)
      return true
    }
    guard first else { return }
    screen = [
      NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil
      ) { [weak self] _ in self?.onScreen(true) },
      NotificationCenter.default.addObserver(
        forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil
      ) { [weak self] _ in self?.onScreen(false) },
    ]
  }

  private func onScreen(_ on: Bool) {
    queue.async { [self] in
      central?.active = on
      // Stay live may only start in the foreground: retry each time the app comes forward.
      if on { updateLive() }
    }
  }

  // MARK: For the plugin (any thread)

  var status: LinkStatus { queue.sync { hub.status } }

  var settings: LinkSettings { queue.sync { store.value.pigeon } }

  func save(_ settings: LinkSettings) throws {
    try queue.sync {
      let s = StoredSettings(settings)
      try store.save(s)
      central?.settings = s
      central?.setEnabled(s.relayEnabled)
      updateLive()
    }
  }

  func proxyPort(_ id: String) throws -> Int {
    try queue.sync {
      guard let uuid = UUID(uuidString: id), let link = central?.links[uuid] else { throw SessionError.noRelay }
      return try link.session.proxyPort()
    }
  }

  func forget(_ id: String) {
    queue.sync {
      guard let uuid = UUID(uuidString: id) else { return }
      central?.forget(uuid)
      hub.remove(uuid)
      updateLive()
    }
  }

  /// Status updates go to sink (called on the link queue) until `detach`.
  func attach(_ sink: @escaping (LinkStatus) -> Void) { queue.sync { hub.sink = sink } }

  func detach() { queue.sync { hub.sink = nil } }

  // MARK: Private

  /// Stay live while a board is in use (also while it reconnects: iOS would refuse to restart the audio from the
  /// background) and the user asked for it or MINERVA is open on one.
  static func liveWanted(_ pebbles: [PebbleStatus], stayLive: Bool) -> Bool {
    pebbles.contains { $0.state != .none && (stayLive || $0.appId == "MINERVA") }
  }

  private func updateLive() {
    let running = live.set(wanted: Self.liveWanted(hub.status.pebbles, stayLive: store.value.stayLive))
    hub.update { $0.live = running }
  }
}

extension TfnLink: CentralDelegate {
  func central(bt: BtState) { hub.update { $0.bt = bt } }

  func central(added link: PebbleLink) { hub.add(link.id, name: link.peripheral.name ?? "") }

  func link(_ link: PebbleLink, state: PebbleState) {
    hub.pebble(link.id) {
      $0.state = state
      // The name can arrive with the connection.
      if let name = link.peripheral.name { $0.name = name }
      if state == .relaying { $0.closedReason = nil }
      if state == .none { $0.appId = "" }
    }
    updateLive()
  }

  func link(_ link: PebbleLink, name: String) { hub.pebble(link.id) { $0.name = name } }

  func link(_ link: PebbleLink, wifiIP: Bool, appID: String) {
    hub.pebble(link.id) {
      $0.wifiIp = wifiIP
      $0.appId = appID
    }
    updateLive()
  }

  func link(_ link: PebbleLink, closed reason: String) { hub.pebble(link.id) { $0.closedReason = reason } }

  func linkTraffic(_ link: PebbleLink) {
    hub.counters(link.id, bytesIn: link.session.bytesIn, bytesOut: link.session.bytesOut)
  }

  func linkEvent() {
    DispatchQueue.main.async { [grace] in grace.touch() }
  }
}
