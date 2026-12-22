import Foundation

/// The latest link status and its delivery to Flutter. State changes go out at once; byte counters are coalesced
/// by a one-shot delay armed by the first change. Every method runs on the link queue.
final class StatusHub {
  /// Delivers a status to the UI; nil while no Flutter engine listens.
  var sink: ((LinkStatus) -> Void)?
  private(set) var status = LinkStatus(
    bt: .unknown, pebble: PebbleState.none, closedReason: nil, wifiIp: false, appId: "", bytesIn: 0, bytesOut: 0,
    live: false)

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

  func counters(bytesIn: Int, bytesOut: Int) {
    status.bytesIn = Int64(bytesIn)
    status.bytesOut = Int64(bytesOut)
    guard pending == nil else { return }
    let item = DispatchWorkItem { [weak self] in self?.send() }
    pending = item
    queue.asyncAfter(deadline: .now() + counterDelay, execute: item)
  }

  private func send() {
    pending?.cancel()
    pending = nil
    sink?(status)
  }
}
