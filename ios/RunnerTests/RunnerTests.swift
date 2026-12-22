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

  init(events: RelayCoreEvents) { self.events = events }

  func start() { started = true }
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

  override func setUp() {
    sent = []
    hub = StatusHub(queue: queue, counterDelay: 0.05)
    queue.sync { hub.sink = { [unowned self] in self.sent.append($0) } }
  }

  func testStateSentAtOnce() {
    queue.sync { hub.update { $0.pebble = .relaying } }
    XCTAssertEqual(sent.count, 1)
    XCTAssertEqual(sent.last?.pebble, .relaying)
  }

  func testUnchangedStateNotSent() {
    queue.sync {
      hub.update { $0.pebble = .relaying }
      hub.update { $0.pebble = .relaying }
    }
    XCTAssertEqual(sent.count, 1)
  }

  func testCountersCoalesced() {
    queue.sync {
      for i in 1...10 { hub.counters(bytesIn: i, bytesOut: 2 * i) }
    }
    XCTAssertEqual(sent.count, 0)
    let done = expectation(description: "coalesced send")
    queue.asyncAfter(deadline: .now() + 0.2) { done.fulfill() }
    wait(for: [done], timeout: 2)
    queue.sync {}
    XCTAssertEqual(sent.count, 1)
    XCTAssertEqual(sent.last?.bytesIn, 10)
    XCTAssertEqual(sent.last?.bytesOut, 20)
  }

  func testNothingSentWithoutListener() {
    queue.sync {
      hub.sink = nil
      hub.update { $0.pebble = .connected }
    }
    XCTAssertTrue(sent.isEmpty)
    XCTAssertEqual(queue.sync { hub.status.pebble }, .connected)
  }
}

final class LiveRuleTests: XCTestCase {
  func testStayLiveSurvivesReconnect() {
    XCTAssertTrue(TfnLink.liveWanted(pebble: .connecting, appId: "", stayLive: true))
    XCTAssertTrue(TfnLink.liveWanted(pebble: .connecting, appId: "MINERVA", stayLive: false))
  }

  func testLiveRule() {
    XCTAssertTrue(TfnLink.liveWanted(pebble: .relaying, appId: "MINERVA", stayLive: false))
    XCTAssertTrue(TfnLink.liveWanted(pebble: .connected, appId: "", stayLive: true))
    XCTAssertFalse(TfnLink.liveWanted(pebble: .relaying, appId: "WEATHER", stayLive: false))
    XCTAssertFalse(TfnLink.liveWanted(pebble: PebbleState.none, appId: "", stayLive: true))
  }
}

private final class NoEvents: RelayCoreEvents {
  func wake() {}
  func state(wifiIP: Bool, appID: String) {}
  func closed(reason: String) {}
}
