import Foundation
import TfnCore

protocol RelaySessionDelegate: AnyObject {
  func session(state: PebbleState)
  /// The relay ended on its own ("bye", "version", "protocol", "core"); the central unsubscribes.
  func sessionClosed(reason: String)
  func session(wifiIP: Bool, appID: String)
  /// bytesIn or bytesOut changed.
  func sessionTraffic()
}

/// One relay per BLE NET subscription. Every method runs on `queue`; core events hop onto it and are dropped
/// when they belong to an older relay.
final class RelaySession {
  typealias CoreFactory = (RelayCoreEvents) throws -> RelayCore

  weak var delegate: RelaySessionDelegate?
  private(set) var bytesIn = 0
  private(set) var bytesOut = 0
  /// Applied to every relay, and to the running one when it changes.
  var settings = StoredSettings() {
    didSet { try? core?.apply(settings) }
  }

  /// The app is on the screen: the board keeps the link fast. Told to every relay, and to the running one on a change.
  var active = false {
    didSet { if active != oldValue { core?.setActive(active) } }
  }

  private let queue: DispatchQueue
  private unowned let writer: BleWriter
  private let makeCore: CoreFactory
  private var core: RelayCore?
  private var pump: Pump?
  private var generation = 0
  /// What the board said since the app asked to subscribe, until iOS confirms the subscription.
  private var early: Data?

  init(queue: DispatchQueue, writer: BleWriter, makeCore: @escaping CoreFactory) {
    self.queue = queue
    self.writer = writer
    self.makeCore = makeCore
  }

  var isRelaying: Bool { core != nil }

  /// The app is about to subscribe. The board starts its stream inside the subscription, so its HELLO can arrive before
  /// iOS confirms: keep it for the relay, which drops everything that comes with no HELLO before it.
  func willSubscribe() {
    release(stopping: true)
    early = Data()
  }

  /// BLE NET tx is subscribed: start a fresh relay (HELLO goes out first).
  func onSubscribed() {
    let first = early ?? Data()
    release(stopping: true)
    generation += 1
    let core: RelayCore
    do {
      core = try makeCore(Events(session: self, generation: generation))
    } catch {
      delegate?.sessionClosed(reason: "core")
      return
    }
    self.core = core
    pump = Pump(writer: writer, core: core)
    try? core.apply(settings)
    core.start()
    if active { core.setActive(true) }
    delegate?.session(state: .relaying)
    if !first.isEmpty { onNotification(first) }
    drain()
  }

  /// Bytes of one tx notification.
  func onNotification(_ data: Data) {
    guard let core else {
      early?.append(data)
      return
    }
    bytesIn += data.count
    delegate?.sessionTraffic()
    // A protocol error closes the core, which reports it through `closed`.
    try? core.receive(data)
  }

  /// Bluetooth can take writes again.
  func onReady() { drain() }

  /// The link dropped: nothing can be sent any more, so no BYE.
  func onDisconnected() { release(stopping: true) }

  /// The user turned the relay off: queue BYE, send what Bluetooth takes now, end the relay.
  func stop() {
    guard let core else { return }
    core.stop()
    drain()
    release(stopping: false)
    delegate?.session(state: .connected)
  }

  /// A 127.0.0.1 port reaching the pebble's web server; throws unless relaying.
  func proxyPort() throws -> Int {
    guard let core else { throw SessionError.noRelay }
    return try core.proxyPort()
  }

  fileprivate func drain() {
    guard let pump else { return }
    let n = pump.drain()
    if n > 0 {
      bytesOut += n
      delegate?.sessionTraffic()
    }
  }

  private func release(stopping: Bool) {
    if stopping { core?.stop() }
    core = nil
    pump = nil
    early = nil
  }

  fileprivate func event(_ generation: Int, _ body: @escaping (RelaySession) -> Void) {
    queue.async { [weak self] in
      guard let self, generation == self.generation, self.core != nil else { return }
      body(self)
    }
  }

  fileprivate func closedByCore(_ reason: String) {
    drain()  // a BYE the core queued (version or protocol error)
    release(stopping: false)
    delegate?.session(state: .connected)
    delegate?.sessionClosed(reason: reason)
  }
}

enum SessionError: Error {
  case noRelay
}

/// Core events tagged with the relay they belong to.
private final class Events: RelayCoreEvents {
  private weak var session: RelaySession?
  private let generation: Int

  init(session: RelaySession, generation: Int) {
    self.session = session
    self.generation = generation
  }

  func wake() { session?.event(generation) { $0.drain() } }

  func state(wifiIP: Bool, appID: String) {
    session?.event(generation) { $0.delegate?.session(wifiIP: wifiIP, appID: appID) }
  }

  func closed(reason: String) { session?.event(generation) { $0.closedByCore(reason) } }
}

/// The Go relay core (core/mobile, bound with gomobile).
final class GoRelay: RelayCore {
  let relay: TfncoreRelay

  init(events: RelayCoreEvents) throws {
    var error: NSError?
    guard let relay = TfncoreNewRelay(GoLink(events), &error) else {
      throw error ?? NSError(domain: "tfn_link", code: 1)
    }
    self.relay = relay
  }

  func start() { relay.start() }
  func setActive(_ on: Bool) { relay.setActive(on) }
  func receive(_ data: Data) throws { try relay.receive(data) }
  func next(_ max: Int) -> Data? { relay.next(max) }
  func stop() { relay.stop() }

  func apply(_ settings: StoredSettings) throws {
    relay.setReach(settings.internet, lan: settings.lan, vpn: settings.vpn)
    try relay.setVPNPrefixes(settings.vpnPrefixes)
  }

  func proxyPort() throws -> Int {
    var port = 0
    try relay.proxyPort(&port)
    return port
  }
}

/// Adapts Go's `Link` callbacks (Go goroutines) to `RelayCoreEvents`.
private final class GoLink: NSObject, TfncoreLinkProtocol {
  private let events: RelayCoreEvents

  init(_ events: RelayCoreEvents) { self.events = events }

  func wake() { events.wake() }
  func state(_ wifiIP: Bool, appID: String?) { events.state(wifiIP: wifiIP, appID: appID ?? "") }
  func closed(_ reason: String?) { events.closed(reason: reason ?? "") }
}
