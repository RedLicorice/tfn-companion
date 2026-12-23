import CoreBluetooth
import Foundation

protocol PebbleLinkDelegate: AnyObject {
  func link(_ link: PebbleLink, state: PebbleState)
  func link(_ link: PebbleLink, name: String)
  /// The board's STATE frame: Wi-Fi has an IP, the open app.
  func link(_ link: PebbleLink, wifiIP: Bool, appID: String)
  /// The relay ended on its own (see `RelaySessionDelegate.sessionClosed`).
  func link(_ link: PebbleLink, closed reason: String)
  /// The relay's byte counters changed.
  func linkTraffic(_ link: PebbleLink)
  /// A Bluetooth event arrived.
  func linkEvent()
}

/// BLE NET (docs/wire.md) of one connected board: finds the service, subscribes and runs its relay. The `Central`
/// owns the connection. Every method runs on the link queue.
final class PebbleLink: NSObject, BleWriter {
  static let service = CBUUID(string: "e8b80001-4f68-4ef0-85dd-4ab07ad0037c")
  static let rxUUID = CBUUID(string: "e8b80002-4f68-4ef0-85dd-4ab07ad0037c")
  static let txUUID = CBUUID(string: "e8b80003-4f68-4ef0-85dd-4ab07ad0037c")

  weak var delegate: PebbleLinkDelegate?
  let peripheral: CBPeripheral
  private(set) var session: RelaySession!
  var id: UUID { peripheral.identifier }

  private var rx: CBCharacteristic?
  private var tx: CBCharacteristic?
  /// A live subscription is being turned off to start over clean (see `subscribe`).
  private var resubscribing = false
  /// The user wants the relay; a late Bluetooth answer must not restart it otherwise.
  private var wanted = true

  init(_ peripheral: CBPeripheral, queue: DispatchQueue, makeCore: @escaping RelaySession.CoreFactory) {
    self.peripheral = peripheral
    super.init()
    peripheral.delegate = self
    session = RelaySession(queue: queue, writer: self, makeCore: makeCore)
    session.delegate = self
  }

  /// The board is connected: start the relay.
  func connected() {
    wanted = true
    delegate?.link(self, state: .connected)
    // Always ask: objects cached from an older connection may be stale (iOS answers from its cache, cheaply).
    peripheral.discoverServices([Self.service])
  }

  /// The connection is gone.
  func lost() {
    session.onDisconnected()
    rx = nil
    tx = nil
    resubscribing = false
  }

  /// The user turned the relay off: say BYE and stop listening.
  func stop() {
    wanted = false
    session.stop()
    unsubscribe()
  }

  private func unsubscribe() {
    if let tx, tx.isNotifying { peripheral.setNotifyValue(false, for: tx) }
  }

  // MARK: BleWriter

  var canSend: Bool { rx != nil && peripheral.canSendWriteWithoutResponse }

  var maxWrite: Int { peripheral.maximumWriteValueLength(for: .withoutResponse) }

  func write(_ data: Data) {
    guard let rx else { return }
    peripheral.writeValue(data, for: rx, type: .withoutResponse)
  }

  // MARK: Subscribing

  private func adopt(_ chars: [CBCharacteristic]) -> Bool {
    rx = chars.first { $0.uuid == Self.rxUUID }
    tx = chars.first { $0.uuid == Self.txUUID }
    return rx != nil && tx != nil
  }

  private func subscribe() {
    guard wanted, let tx else { return }
    if tx.isNotifying {
      // Restored with the subscription alive: notifications already in flight could start mid-frame in a new
      // relay's decoder, so cycle the subscription; the board restarts its side and both send HELLO.
      resubscribing = true
      peripheral.setNotifyValue(false, for: tx)
    } else {
      session.willSubscribe()
      peripheral.setNotifyValue(true, for: tx)
    }
  }
}

extension PebbleLink: CBPeripheralDelegate {
  func peripheralDidUpdateName(_ p: CBPeripheral) { delegate?.link(self, name: p.name ?? "") }

  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    delegate?.linkEvent()
    guard wanted else { return }
    guard let service = p.services?.first(where: { $0.uuid == Self.service }) else {
      // An error, or a firmware without BLE NET: say so instead of looking busy forever.
      delegate?.link(self, closed: "service")
      return
    }
    if let chars = service.characteristics, adopt(chars) {
      subscribe()
    } else {
      p.discoverCharacteristics([Self.rxUUID, Self.txUUID], for: service)
    }
  }

  func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    delegate?.linkEvent()
    guard service.uuid == Self.service, wanted else { return }
    guard let chars = service.characteristics, adopt(chars) else {
      delegate?.link(self, closed: "service")
      return
    }
    subscribe()
  }

  func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
    delegate?.linkEvent()
    guard c.uuid == Self.txUUID, wanted else { return }
    if error != nil {
      // Refused (e.g. not the bonded iPhone on an encrypted link): say so instead of looking connected forever.
      resubscribing = false
      session.onDisconnected()
      delegate?.link(self, closed: "subscribe")
      return
    }
    if c.isNotifying {
      session.onSubscribed()
    } else if resubscribing {
      resubscribing = false
      session.willSubscribe()
      p.setNotifyValue(true, for: c)
    }
  }

  func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
    delegate?.linkEvent()
    guard c.uuid == Self.txUUID, let value = c.value else { return }
    session.onNotification(value)
  }

  func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { session.onReady() }

  func peripheral(_ p: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
    delegate?.linkEvent()
    // The firmware option was turned off or on: drop the relay and look for BLE NET again.
    guard wanted, invalidatedServices.contains(where: { $0.uuid == Self.service }) || rx == nil else { return }
    lost()
    connected()
  }
}

extension PebbleLink: RelaySessionDelegate {
  func session(state: PebbleState) { delegate?.link(self, state: state) }

  func sessionClosed(reason: String) {
    // The board ended the relay: stop listening until the next connection or until the user re-enables it.
    unsubscribe()
    delegate?.link(self, closed: reason)
  }

  func session(wifiIP: Bool, appID: String) { delegate?.link(self, wifiIP: wifiIP, appID: appID) }

  func sessionTraffic() { delegate?.linkTraffic(self) }
}
