import Foundation

/// Where relay bytes go: BLE NET rx, written without response.
protocol BleWriter: AnyObject {
  /// Bluetooth can take another write now.
  var canSend: Bool { get }
  /// The largest write Bluetooth takes at once.
  var maxWrite: Int { get }
  func write(_ data: Data)
}

/// The relay as the link sees it (the Go core in the app, a fake in tests).
protocol RelayCore: AnyObject {
  func start()
  /// The app is on the screen, or no longer.
  func setActive(_ on: Bool)
  func receive(_ data: Data) throws
  /// Up to max bytes of the outbound stream, nil when nothing is queued.
  func next(_ max: Int) -> Data?
  func stop()
  /// Reach toggles and VPN prefixes.
  func apply(_ settings: StoredSettings) throws
  /// A 127.0.0.1 port reaching the pebble's web server.
  func proxyPort() throws -> Int
}

/// Events of a relay core. Any thread.
protocol RelayCoreEvents: AnyObject {
  func wake()
  func state(wifiIP: Bool, appID: String)
  func closed(reason: String)
}

/// Moves the relay's outbound bytes to Bluetooth while Bluetooth takes them. Never waits: when Bluetooth is busy
/// the bytes stay in the core until the next `peripheralIsReady(toSendWriteWithoutResponse:)`.
final class Pump {
  private let writer: BleWriter
  private let core: RelayCore

  init(writer: BleWriter, core: RelayCore) {
    self.writer = writer
    self.core = core
  }

  /// Writes until the core is empty or Bluetooth is busy; returns the bytes written.
  @discardableResult
  func drain() -> Int {
    var written = 0
    while writer.canSend, let chunk = core.next(writer.maxWrite) {
      writer.write(chunk)
      written += chunk.count
    }
    return written
  }
}
