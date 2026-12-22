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

  private let queue: DispatchQueue
  private let writer: BleWriter
  private let makeCore: CoreFactory
  private var core: RelayCore?
  private var pump: Pump?
  private var generation = 0

  init(queue: DispatchQueue, writer: BleWriter, makeCore: @escaping CoreFactory) {
    self.queue = queue
    self.writer = writer
    self.makeCore = makeCore
  }

  var isRelaying: Bool { core != nil }

  /// BLE NET tx is subscribed: start a fresh relay (HELLO goes out first).
  func onSubscribed() {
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
    core.start()
    delegate?.session(state: .relaying)
    drain()
  }

  /// Bytes of one tx notification.
  func onNotification(_ data: Data) {
    guard let core else { return }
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
  func receive(_ data: Data) throws { try relay.receive(data) }
  func next(_ max: Int) -> Data? { relay.next(max) }
  func stop() { relay.stop() }
}

/// Adapts Go's `Link` callbacks (Go goroutines) to `RelayCoreEvents`.
private final class GoLink: NSObject, TfncoreLinkProtocol {
  private let events: RelayCoreEvents

  init(_ events: RelayCoreEvents) { self.events = events }

  func wake() { events.wake() }
  func state(_ wifiIP: Bool, appID: String?) { events.state(wifiIP: wifiIP, appID: appID ?? "") }
  func closed(_ reason: String?) { events.closed(reason: reason ?? "") }
}
