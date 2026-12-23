import Foundation

/// The latest link status and its delivery to Flutter. State changes go out at once; byte counters are coalesced
/// by a one-shot delay armed by the first change. Every method runs on the link queue.
final class StatusHub {
  /// Delivers a status to the UI; nil while no Flutter engine listens.
  var sink: ((LinkStatus) -> Void)?
  private(set) var status = LinkStatus(bt: .unknown, live: false, pebbles: [])

  private let queue: DispatchQueue
  private let counterDelay: TimeInterval
  private var pending: DispatchWorkItem?

  init(queue: DispatchQueue, counterDelay: TimeInterval = 1) {
    self.queue = queue
    self.counterDelay = counterDelay
  }

  /// Applies a state change; sends it when something changed.
  func update(_ change: (inout LinkStatus) -> Void) {
    var next = status
    change(&next)
    guard next != status else { return }
    status = next
    send()
  }

  /// Adds a board, in the order the app met them; a known one stays (Bluetooth was off and on).
  func add(_ id: UUID, name: String) {
    guard index(id) == nil else { return }
    update {
      $0.pebbles.append(
        PebbleStatus(
          id: id.uuidString, name: name, state: PebbleState.none, closedReason: nil, wifiIp: false, appId: "",
          bytesIn: 0, bytesOut: 0))
    }
  }

  func remove(_ id: UUID) { update { $0.pebbles.removeAll { $0.id == id.uuidString } } }

  /// `update` of one board; nothing for an unknown one.
  func pebble(_ id: UUID, _ change: (inout PebbleStatus) -> Void) {
    guard let i = index(id) else { return }
    update { change(&$0.pebbles[i]) }
  }

  func counters(_ id: UUID, bytesIn: Int, bytesOut: Int) {
    guard let i = index(id) else { return }
    status.pebbles[i].bytesIn = Int64(bytesIn)
    status.pebbles[i].bytesOut = Int64(bytesOut)
    guard pending == nil else { return }
    let item = DispatchWorkItem { [weak self] in self?.send() }
    pending = item
    queue.asyncAfter(deadline: .now() + counterDelay, execute: item)
  }

  private func index(_ id: UUID) -> Int? { status.pebbles.firstIndex { $0.id == id.uuidString } }

  private func send() {
    pending?.cancel()
    pending = nil
    sink?(status)
  }
}
