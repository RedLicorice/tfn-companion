import CoreBluetooth
import Foundation

protocol CentralDelegate: AnyObject {
  func central(bt: BtState)
  func central(pebble: PebbleState)
  /// The pebble's STATE frame: Wi-Fi has an IP, the open app.
  func central(wifiIP: Bool, appID: String)
  /// The relay ended on its own (see `RelaySessionDelegate.sessionClosed`).
  func centralClosed(reason: String)
  /// The relay's byte counters changed.
  func centralTraffic()
  /// A Bluetooth event arrived (background grace hook).
  func centralEvent()
}

/// The CoreBluetooth side of the link. It only adds a use of the pebble's existing connection: it never pairs and
/// only touches BLE NET (docs/wire.md). All delegate calls run on `queue`.
final class Central: NSObject, BleWriter {
  static let service = CBUUID(string: "e8b80001-4f68-4ef0-85dd-4ab07ad0037c")
  static let rxUUID = CBUUID(string: "e8b80002-4f68-4ef0-85dd-4ab07ad0037c")
  static let txUUID = CBUUID(string: "e8b80003-4f68-4ef0-85dd-4ab07ad0037c")
  static let restoreID = "io.github.redlicorice.tfncompanion.central"
  private static let pebbleKey = "link.pebble"
  /// One-shot delay before retrying a connection that failed outright.
  private static let retryDelay: TimeInterval = 5

  weak var delegate: CentralDelegate?
  private(set) var session: RelaySession!

  private let queue: DispatchQueue
  private let defaults: UserDefaults
  private var manager: CBCentralManager?
  private var peripheral: CBPeripheral?
  private var rx: CBCharacteristic?
  private var tx: CBCharacteristic?
  private var enabled = true
  /// A live subscription is being turned off to start over clean (see `subscribe`).
  private var resubscribing = false

  init(queue: DispatchQueue, defaults: UserDefaults, makeCore: @escaping RelaySession.CoreFactory) {
    self.queue = queue
    self.defaults = defaults
    super.init()
    session = RelaySession(queue: queue, writer: self, makeCore: makeCore)
    session.delegate = self
  }

  /// Creates the central manager (restoring the state iOS saved). Call on `queue`, once.
  func start(enabled: Bool) {
    self.enabled = enabled
    manager = CBCentralManager(
      delegate: self, queue: queue,
      options: [
        CBCentralManagerOptionRestoreIdentifierKey: Self.restoreID,
        CBCentralManagerOptionShowPowerAlertKey: false,
      ])
  }

  /// The user turned the relay on or off. Call on `queue`.
  func setEnabled(_ on: Bool) {
    guard on != enabled else { return }
    enabled = on
    if on {
      find()
    } else {
      session.stop()
      if let peripheral, let tx, tx.isNotifying { peripheral.setNotifyValue(false, for: tx) }
      // Ends only this app's use of the connection; the system keeps the pebble's iPhone link.
      if let peripheral { manager?.cancelPeripheralConnection(peripheral) }
      delegate?.central(pebble: .none)
    }
  }

  // MARK: BleWriter

  var canSend: Bool {
    guard let peripheral, rx != nil else { return false }
    return peripheral.canSendWriteWithoutResponse
  }

  var maxWrite: Int { peripheral?.maximumWriteValueLength(for: .withoutResponse) ?? 20 }

  func write(_ data: Data) {
    guard let peripheral, let rx else { return }
    peripheral.writeValue(data, for: rx, type: .withoutResponse)
  }

  // MARK: Finding the pebble

  private func find() {
    guard enabled, let manager, manager.state == .poweredOn else { return }
    if let peripheral {
      use(peripheral)
      return
    }
    if let saved = defaults.string(forKey: Self.pebbleKey).flatMap(UUID.init(uuidString:)),
      let known = manager.retrievePeripherals(withIdentifiers: [saved]).first
    {
      use(known)
    } else if let connected = manager.retrieveConnectedPeripherals(withServices: [Self.service]).first {
      use(connected)
    } else {
      // The pebble does not advertise BLE NET, so a scan would never find it: wait for iOS to connect it (the
      // iPhone link) and hear about it through a connection event.
      manager.registerForConnectionEvents(options: [.serviceUUIDs: [Self.service]])
      delegate?.central(pebble: .none)
    }
  }

  private func use(_ p: CBPeripheral) {
    peripheral = p
    p.delegate = self
    defaults.set(p.identifier.uuidString, forKey: Self.pebbleKey)
    if p.state == .connected {
      delegate?.central(pebble: .connected)
      p.discoverServices([Self.service])
    } else {
      delegate?.central(pebble: .connecting)
      // A pending connection: iOS completes it whenever the pebble is in range, with no timeout.
      manager?.connect(p, options: nil)
    }
  }

  private func discoverCharacteristics(_ p: CBPeripheral, _ service: CBService) {
    if let chars = service.characteristics, adopt(chars) {
      subscribe(p)
    } else {
      p.discoverCharacteristics([Self.rxUUID, Self.txUUID], for: service)
    }
  }

  private func adopt(_ chars: [CBCharacteristic]) -> Bool {
    rx = chars.first { $0.uuid == Self.rxUUID }
    tx = chars.first { $0.uuid == Self.txUUID }
    return rx != nil && tx != nil
  }

  private func subscribe(_ p: CBPeripheral) {
    guard enabled, let tx else { return }
    if tx.isNotifying {
      // Restored with the subscription alive: notifications already in flight could start mid-frame in a new
      // relay's decoder, so cycle the subscription; the pebble restarts its side and both send HELLO.
      resubscribing = true
      p.setNotifyValue(false, for: tx)
    } else {
      p.setNotifyValue(true, for: tx)
    }
  }

  private func lost() {
    session.onDisconnected()
    rx = nil
    tx = nil
    resubscribing = false
  }
}

extension Central: CBCentralManagerDelegate {
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    delegate?.centralEvent()
    switch central.state {
    case .poweredOn:
      delegate?.central(bt: .on)
      find()
    case .poweredOff:
      delegate?.central(bt: .off)
      lost()
      delegate?.central(pebble: .none)
    case .unauthorized:
      delegate?.central(bt: .unauthorized)
    case .unsupported:
      delegate?.central(bt: .unsupported)
    default:
      delegate?.central(bt: .unknown)
    }
  }

  func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
    delegate?.centralEvent()
    if let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
      peripheral = restored
      restored.delegate = self
    }
    // find() runs at poweredOn and picks up the restored peripheral.
  }

  func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
    delegate?.centralEvent()
    delegate?.central(pebble: .connected)
    // Always ask: objects cached from an older connection may be stale (iOS answers from its cache, cheaply).
    p.discoverServices([Self.service])
  }

  func centralManager(
    _ central: CBCentralManager, connectionEventDidOccur event: CBConnectionEvent, for p: CBPeripheral
  ) {
    delegate?.centralEvent()
    guard event == .peerConnected, peripheral == nil, enabled else { return }
    use(p)
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
    delegate?.centralEvent()
    queue.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
      guard let self, self.enabled, self.peripheral === p, p.state == .disconnected else { return }
      self.manager?.connect(p, options: nil)
    }
  }

  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
    delegate?.centralEvent()
    lost()
    guard enabled, central.state == .poweredOn, peripheral === p else { return }
    delegate?.central(pebble: .connecting)
    central.connect(p, options: nil)
  }
}

extension Central: CBPeripheralDelegate {
  func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
    delegate?.centralEvent()
    guard let service = p.services?.first(where: { $0.uuid == Self.service }) else { return }
    discoverCharacteristics(p, service)
  }

  func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    delegate?.centralEvent()
    guard service.uuid == Self.service, let chars = service.characteristics, adopt(chars) else { return }
    subscribe(p)
  }

  func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
    delegate?.centralEvent()
    guard c.uuid == Self.txUUID, enabled else { return }
    if error != nil {
      // Refused (e.g. not the bonded iPhone on an encrypted link): say so instead of looking connected forever.
      resubscribing = false
      delegate?.centralClosed(reason: "subscribe")
      return
    }
    if c.isNotifying {
      session.onSubscribed()
    } else if resubscribing {
      resubscribing = false
      p.setNotifyValue(true, for: c)
    }
  }

  func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
    delegate?.centralEvent()
    guard c.uuid == Self.txUUID, let value = c.value else { return }
    session.onNotification(value)
  }

  func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
    session.onReady()
  }

  func peripheral(_ p: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
    delegate?.centralEvent()
    // The firmware option was turned off or on: drop the relay and look for BLE NET again.
    guard invalidatedServices.contains(where: { $0.uuid == Self.service }) || rx == nil else { return }
    lost()
    delegate?.central(pebble: .connected)
    p.discoverServices([Self.service])
  }
}

extension Central: RelaySessionDelegate {
  func session(state: PebbleState) { delegate?.central(pebble: state) }

  func sessionClosed(reason: String) {
    // The pebble ended the relay: stop listening until the next connection or until the user re-enables it.
    if let peripheral, let tx, tx.isNotifying { peripheral.setNotifyValue(false, for: tx) }
    delegate?.centralClosed(reason: reason)
  }

  func session(wifiIP: Bool, appID: String) { delegate?.central(wifiIP: wifiIP, appID: appID) }

  func sessionTraffic() { delegate?.centralTraffic() }
}
