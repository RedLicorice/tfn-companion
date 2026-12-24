import XCTest

@testable import tfn_link

// All native tests live in this file: it is the only source the RunnerTests target lists.

final class FakeWriter: BleWriter {
  var canSend = true
  var maxWrite = 4
  var writes: [Data] = []
  /// Turns canSend off after this many writes (nil: never).
  var busyAfter: Int?

  func write(_ data: Data) {
    writes.append(data)
    if let n = busyAfter, writes.count >= n { canSend = false }
  }
}

final class FakeCore: RelayCore {
  let events: RelayCoreEvents
  var outbound: [Data] = []
  var received: [Data] = []
  var started = false
  var stopped = false
  var applied: [StoredSettings] = []
  var active: [Bool] = []

  init(events: RelayCoreEvents) { self.events = events }

  func start() { started = true }
  func setActive(_ on: Bool) { active.append(on) }
  func receive(_ data: Data) throws { received.append(data) }
  func next(_ max: Int) -> Data? {
    guard !outbound.isEmpty else { return nil }
    let chunk = outbound.removeFirst()
    precondition(chunk.count <= max, "fake chunk larger than max")
    return chunk
  }
  func stop() { stopped = true }
  func apply(_ settings: StoredSettings) throws { applied.append(settings) }
  func proxyPort() throws -> Int { 8080 }
}

final class SessionRecorder: RelaySessionDelegate {
  var states: [PebbleState] = []
  var closedReasons: [String] = []
  var pebbleStates: [(Bool, String)] = []

  func session(state: PebbleState) { states.append(state) }
  func sessionClosed(reason: String) { closedReasons.append(reason) }
  func session(wifiIP: Bool, appID: String) { pebbleStates.append((wifiIP, appID)) }
  func sessionTraffic() {}
}

final class PumpTests: XCTestCase {
  func testPumpWritesUntilEmpty() {
    let writer = FakeWriter()
    let core = FakeCore(events: NoEvents())
    core.outbound = [Data([1, 2, 3, 4]), Data([5, 6]), Data([7])]
    let pump = Pump(writer: writer, core: core)

    XCTAssertEqual(pump.drain(), 7)

    XCTAssertEqual(writer.writes, [Data([1, 2, 3, 4]), Data([5, 6]), Data([7])])
    XCTAssertTrue(writer.writes.allSatisfy { $0.count <= writer.maxWrite })
  }

  func testPumpStopsWhenBusyAndResumes() {
    let writer = FakeWriter()
    writer.busyAfter = 1
    let core = FakeCore(events: NoEvents())
    core.outbound = [Data([1]), Data([2]), Data([3])]
    let pump = Pump(writer: writer, core: core)

    pump.drain()
    XCTAssertEqual(writer.writes.count, 1)
    XCTAssertEqual(core.outbound.count, 2, "bytes wait in the core while Bluetooth is busy")

    writer.busyAfter = nil
    writer.canSend = true
    pump.drain()
    XCTAssertEqual(writer.writes, [Data([1]), Data([2]), Data([3])])
  }
}

final class RelaySessionTests: XCTestCase {
  private let queue = DispatchQueue(label: "test.link")
  private var writer: FakeWriter!
  private var cores: [FakeCore] = []
  private var recorder: SessionRecorder!
  private var session: RelaySession!

  override func setUp() {
    writer = FakeWriter()
    cores = []
    recorder = SessionRecorder()
    session = RelaySession(queue: queue, writer: writer) { [unowned self] events in
      let core = FakeCore(events: events)
      self.cores.append(core)
      return core
    }
    session.delegate = recorder
  }

  /// Runs body on the link queue, then lets queued events run.
  private func onQueue(_ body: () -> Void) {
    queue.sync(execute: body)
    queue.sync {}
  }

  func testSubscribeStartsRelay() {
    onQueue { session.onSubscribed() }
    XCTAssertEqual(cores.count, 1)
    XCTAssertTrue(cores[0].started)
    XCTAssertEqual(recorder.states.last, .relaying)
  }

  func testHelloBeforeTheConfirmationIsKept() {
    onQueue {
      session.willSubscribe()
      session.onNotification(Data([0, 2]))
      session.onNotification(Data([0, 1, 0]))
    }
    XCTAssertTrue(cores.isEmpty)
    onQueue { session.onSubscribed() }
    XCTAssertEqual(cores[0].received, [Data([0, 2, 0, 1, 0])])
    onQueue { session.onNotification(Data([3])) }
    XCTAssertEqual(cores[0].received.last, Data([3]))
    XCTAssertEqual(session.bytesIn, 6)
  }

  func testBytesOfALostSubscriptionAreNotKept() {
    onQueue {
      session.willSubscribe()
      session.onNotification(Data([0, 2]))
      session.onDisconnected()
      session.onNotification(Data([9]))
      session.willSubscribe()
      session.onSubscribed()
    }
    XCTAssertTrue(cores[0].received.isEmpty)
  }

  func testWakeDrainsToBluetooth() {
    onQueue { session.onSubscribed() }
    cores[0].outbound = [Data([9, 9])]
    cores[0].events.wake()
    queue.sync {}
    XCTAssertEqual(writer.writes, [Data([9, 9])])
    XCTAssertEqual(session.bytesOut, 2)
  }

  func testReconnectMakesFreshRelay() {
    onQueue { session.onSubscribed() }
    let first = cores[0]
    onQueue { session.onDisconnected() }
    XCTAssertTrue(first.stopped)
    onQueue { session.onSubscribed() }
    XCTAssertEqual(cores.count, 2)
    let second = cores[1]
    XCTAssertFalse(first === second)

    onQueue { session.onNotification(Data([1, 2, 3])) }
    XCTAssertEqual(second.received, [Data([1, 2, 3])])
    XCTAssertTrue(first.received.isEmpty)

    // A late event of the old relay is ignored.
    first.outbound = [Data([7])]
    first.events.wake()
    first.events.closed(reason: "bye")
    queue.sync {}
    XCTAssertTrue(writer.writes.isEmpty)
    XCTAssertTrue(recorder.closedReasons.isEmpty)
  }

  func testPeerByeUnsubscribes() {
    onQueue { session.onSubscribed() }
    cores[0].events.closed(reason: "bye")
    queue.sync {}
    XCTAssertEqual(recorder.closedReasons, ["bye"])
    XCTAssertEqual(recorder.states.last, .connected)

    onQueue { session.onNotification(Data([1])) }
    XCTAssertTrue(cores[0].received.isEmpty, "a closed relay gets no more bytes")
  }

  func testClosedDrainsFinalBye() {
    onQueue { session.onSubscribed() }
    cores[0].outbound = [Data([2, 0, 0])]  // BYE queued by the core on a version mismatch
    cores[0].events.closed(reason: "version")
    queue.sync {}
    XCTAssertEqual(writer.writes, [Data([2, 0, 0])])
  }

  func testStopDrainsByeAndIgnoresStoppedEvent() {
    onQueue { session.onSubscribed() }
    cores[0].outbound = [Data([2, 0, 0])]
    onQueue {
      session.stop()
    }
    XCTAssertTrue(cores[0].stopped)
    XCTAssertEqual(writer.writes, [Data([2, 0, 0])])
    cores[0].events.closed(reason: "stopped")
    queue.sync {}
    XCTAssertTrue(recorder.closedReasons.isEmpty)
  }

  func testNewRelayGetsSettings() {
    var s = StoredSettings()
    s.lan = false
    onQueue { session.settings = s }
    onQueue { session.onSubscribed() }
    XCTAssertEqual(cores[0].applied.last, s)

    s.vpn = false
    onQueue { session.settings = s }
    XCTAssertEqual(cores[0].applied.last, s, "a change reaches the running relay")
  }

  func testTheBoardHearsWhetherTheAppIsOnTheScreen() {
    onQueue { session.onSubscribed() }
    XCTAssertEqual(cores[0].active, [], "a background start says nothing")
    onQueue {
      session.active = true
      session.active = true
      session.active = false
      session.active = true
    }
    XCTAssertEqual(cores[0].active, [true, false, true])
    onQueue { session.onSubscribed() }
    XCTAssertEqual(cores[1].active, [true], "a new relay is told at its start")
  }

  func testStatePassesThrough() {
    onQueue { session.onSubscribed() }
    cores[0].events.state(wifiIP: true, appID: "MINERVA")
    queue.sync {}
    XCTAssertEqual(recorder.pebbleStates.count, 1)
    XCTAssertEqual(recorder.pebbleStates.first?.0, true)
    XCTAssertEqual(recorder.pebbleStates.first?.1, "MINERVA")
  }
}

final class SettingsTests: XCTestCase {
  private var defaults: UserDefaults!

  override func setUp() {
    defaults = UserDefaults(suiteName: "SettingsTests")
    defaults.removePersistentDomain(forName: "SettingsTests")
  }

  func testDefaults() {
    let v = SettingsStore(defaults: defaults).value
    XCTAssertTrue(v.relayEnabled)
    XCTAssertTrue(v.internet && v.lan && v.vpn)
    XCTAssertEqual(v.vpnPrefixes, "")
    XCTAssertFalse(v.stayLive)
  }

  func testBadPrefixKeepsOld() throws {
    let store = SettingsStore(defaults: defaults)
    var s = StoredSettings()
    s.vpnPrefixes = "10.8.0.0/24"
    try store.save(s)
    s.vpnPrefixes = "10.8.0.0/24,x"
    XCTAssertThrowsError(try store.save(s)) { error in
      guard case SettingsError.vpnPrefixes = error else { return XCTFail("wrong error \(error)") }
    }
    XCTAssertEqual(store.value.vpnPrefixes, "10.8.0.0/24")
    XCTAssertEqual(SettingsStore(defaults: defaults).value.vpnPrefixes, "10.8.0.0/24")
  }

  func testPrefixRules() {
    XCTAssertNil(SettingsStore.prefixError(""))
    XCTAssertNil(SettingsStore.prefixError(" 10.8.0.0/24 , 100.64.0.0/10"))
    XCTAssertNotNil(SettingsStore.prefixError("10.8.0.0"))
    XCTAssertNotNil(SettingsStore.prefixError("10.8.0.0/33"))
    XCTAssertNotNil(SettingsStore.prefixError("10.8.0.256/24"))
    XCTAssertNotNil(SettingsStore.prefixError("fd00::/8"))
    // The Go core's rule: what it would refuse is refused here.
    XCTAssertNotNil(SettingsStore.prefixError("010.0.0.0/8"))
    XCTAssertNotNil(SettingsStore.prefixError("10.0.0.0/08"))
    XCTAssertNotNil(SettingsStore.prefixError("+10.0.0.0/8"))
  }

  func testRoundTrip() throws {
    var s = StoredSettings()
    s.relayEnabled = false
    s.lan = false
    s.stayLive = true
    s.vpnPrefixes = "10.8.0.0/24"
    try SettingsStore(defaults: defaults).save(s)
    XCTAssertEqual(SettingsStore(defaults: defaults).value, s)
  }
}

final class StatusHubTests: XCTestCase {
  private let queue = DispatchQueue(label: "test.hub")
  private var sent: [LinkStatus] = []
  private var hub: StatusHub!
  private let a = UUID()
  private let b = UUID()

  override func setUp() {
    sent = []
    hub = StatusHub(queue: queue, counterDelay: 0.05)
    queue.sync {
      hub.add(a, name: "A")
      hub.add(b, name: "B")
      hub.sink = { [unowned self] in self.sent.append($0) }
    }
  }

  func testStateSentAtOnce() {
    queue.sync { hub.pebble(b) { $0.state = .relaying } }
    XCTAssertEqual(sent.count, 1)
    XCTAssertEqual(sent.last?.pebbles.map(\.state), [PebbleState.none, .relaying], "only that board changes")
  }

  func testUnchangedStateNotSent() {
    queue.sync {
      hub.pebble(a) { $0.state = .relaying }
      hub.pebble(a) { $0.state = .relaying }
    }
    XCTAssertEqual(sent.count, 1)
  }

  func testCountersCoalesced() {
    queue.sync {
      for i in 1...10 { hub.counters(a, bytesIn: i, bytesOut: 2 * i) }
      hub.counters(b, bytesIn: 5, bytesOut: 6)
    }
    XCTAssertEqual(sent.count, 0)
    let done = expectation(description: "coalesced send")
    queue.asyncAfter(deadline: .now() + 0.2) { done.fulfill() }
    wait(for: [done], timeout: 2)
    queue.sync {}
    XCTAssertEqual(sent.count, 1)
    XCTAssertEqual(sent.last?.pebbles.map(\.bytesIn), [10, 5])
    XCTAssertEqual(sent.last?.pebbles.map(\.bytesOut), [20, 6])
  }

  func testNothingSentWithoutListener() {
    queue.sync {
      hub.sink = nil
      hub.pebble(a) { $0.state = .connected }
    }
    XCTAssertTrue(sent.isEmpty)
    XCTAssertEqual(queue.sync { hub.status.pebbles[0].state }, .connected)
  }

  func testABoardMetAgainStaysOneBoard() {
    queue.sync {
      hub.pebble(a) { $0.appId = "CLOCK" }
      hub.add(a, name: "")
    }
    XCTAssertEqual(queue.sync { hub.status.pebbles.map(\.name) }, ["A", "B"])
    XCTAssertEqual(queue.sync { hub.status.pebbles[0].appId }, "CLOCK")
  }

  func testRemovedBoardIsGoneAndIgnored() {
    queue.sync {
      hub.remove(a)
      hub.pebble(a) { $0.state = .relaying }
      hub.counters(a, bytesIn: 1, bytesOut: 1)
    }
    XCTAssertEqual(sent.count, 1)
    XCTAssertEqual(sent.last?.pebbles.map(\.name), ["B"])
  }
}

final class LiveRuleTests: XCTestCase {
  private func board(_ state: PebbleState, _ app: String = "") -> PebbleStatus {
    PebbleStatus(
      id: UUID().uuidString, name: "", state: state, closedReason: nil, wifiIp: false, appId: app, bytesIn: 0,
      bytesOut: 0)
  }

  func testStayLiveSurvivesReconnect() {
    XCTAssertTrue(TfnLink.liveWanted([board(.connecting)], stayLive: true))
    XCTAssertTrue(TfnLink.liveWanted([board(.connecting, "MINERVA")], stayLive: false))
  }

  func testLiveRule() {
    XCTAssertTrue(TfnLink.liveWanted([board(.relaying, "WEATHER"), board(.relaying, "MINERVA")], stayLive: false))
    XCTAssertTrue(TfnLink.liveWanted([board(PebbleState.none), board(.connected)], stayLive: true))
    XCTAssertFalse(TfnLink.liveWanted([board(.relaying, "WEATHER")], stayLive: false))
    XCTAssertFalse(TfnLink.liveWanted([board(PebbleState.none)], stayLive: true))
    XCTAssertFalse(TfnLink.liveWanted([], stayLive: true))
  }
}

final class SavedPebblesTests: XCTestCase {
  private var defaults: UserDefaults!

  override func setUp() {
    defaults = UserDefaults(suiteName: "SavedPebblesTests")
    defaults.removePersistentDomain(forName: "SavedPebblesTests")
  }

  func testKeepsThePebbleOfTheFirstVersion() {
    let old = UUID()
    let new = UUID()
    defaults.set(old.uuidString, forKey: "link.pebble")
    let saved = SavedPebbles(defaults: defaults)
    XCTAssertEqual(saved.ids, [old])
    saved.add(new)
    saved.add(new)
    XCTAssertEqual(SavedPebbles(defaults: defaults).ids, [old, new])
  }

  func testForgottenStaysForgotten() {
    let old = UUID()
    defaults.set(old.uuidString, forKey: "link.pebble")
    SavedPebbles(defaults: defaults).remove(old)
    XCTAssertEqual(SavedPebbles(defaults: defaults).ids, [])
  }
}

private final class NoEvents: RelayCoreEvents {
  func wake() {}
  func state(wifiIP: Bool, appID: String) {}
  func closed(reason: String) {}
}
