import CoreBluetooth
import Foundation

protocol CentralDelegate: PebbleLinkDelegate {
  func central(bt: BtState)
  /// The app started to use this board.
  func central(added link: PebbleLink)
}

/// The CoreBluetooth side of the link: one `PebbleLink` per board. It only adds a use of connections iOS already has
/// or restores: it never pairs. All delegate calls run on `queue`.
final class Central: NSObject {
  static let restoreID = "io.github.redlicorice.tfncompanion.central"
  /// One-shot delay before retrying a connection that failed outright.
  private static let retryDelay: TimeInterval = 5

  weak var delegate: CentralDelegate?
  private(set) var links: [UUID: PebbleLink] = [:]
  /// Applied to every relay, running or new.
  var settings = StoredSettings() {
    didSet { for link in links.values { link.session.settings = settings } }
  }

  /// The app is on the screen: told to every board, now and when it connects.
  var active = false {
    didSet { for link in links.values { link.session.active = active } }
  }

  private let queue: DispatchQueue
  private let saved: SavedPebbles
  private let makeCore: RelaySession.CoreFactory
  private var manager: CBCentralManager?
  private var enabled = true

  init(queue: DispatchQueue, defaults: UserDefaults, makeCore: @escaping RelaySession.CoreFactory) {
    self.queue = queue
    self.makeCore = makeCore
    saved = SavedPebbles(defaults: defaults)
    super.init()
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
      for link in links.values {
        release(link)
        delegate?.link(link, state: .none)
      }
    }
  }

  /// Stops looking for a board. Call on `queue`.
  func forget(_ id: UUID) {
    saved.remove(id)
    guard let link = links.removeValue(forKey: id) else { return }
    release(link)
  }

  /// Ends only this app's use of the connection; the system keeps the board's iPhone link.
  private func release(_ link: PebbleLink) {
    link.stop()
    manager?.cancelPeripheralConnection(link.peripheral)
  }

  private func dropAll() {
    for link in links.values {
      link.lost()
      delegate?.link(link, state: .none)
    }
    links = [:]
  }

  // MARK: Finding the boards

  private func find() {
    guard enabled, let manager, manager.state == .poweredOn else { return }
    // The boards do not advertise BLE NET, so a scan would never find one: iOS connects them (the iPhone link), and
    // the app hears about a new one through a connection event.
    manager.registerForConnectionEvents(options: [.serviceUUIDs: [PebbleLink.service]])
    let known = manager.retrievePeripherals(withIdentifiers: saved.ids)
    let connected = manager.retrieveConnectedPeripherals(withServices: [PebbleLink.service])
    var seen = Set<UUID>()
    for p in links.values.map(\.peripheral) + known + connected where seen.insert(p.identifier).inserted { use(p) }
  }

  @discardableResult
  private func adopt(_ p: CBPeripheral) -> PebbleLink {
    if let link = links[p.identifier] { return link }
    let link = PebbleLink(p, queue: queue, makeCore: makeCore)
    link.delegate = delegate
    link.session.settings = settings
    link.session.active = active
    links[p.identifier] = link
    saved.add(p.identifier)
    delegate?.central(added: link)
    return link
  }

  private func use(_ p: CBPeripheral) {
    let link = adopt(p)
    if p.state == .connected {
      link.connected()
    } else {
      delegate?.link(link, state: .connecting)
      // A pending connection: iOS completes it whenever the board is in range, with no timeout.
      manager?.connect(p, options: nil)
    }
  }
}

extension Central: CBCentralManagerDelegate {
  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    delegate?.linkEvent()
    // Below poweredOn every connection is gone, and iOS may invalidate the peripheral objects too: start over from
    // the saved ids at the next poweredOn.
    if central.state != .poweredOn { dropAll() }
    switch central.state {
    case .poweredOn:
      delegate?.central(bt: .on)
      find()
    case .poweredOff:
      delegate?.central(bt: .off)
    case .unauthorized:
      delegate?.central(bt: .unauthorized)
    case .unsupported:
      delegate?.central(bt: .unsupported)
    default:
      delegate?.central(bt: .unknown)
    }
  }

  func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
    delegate?.linkEvent()
    // find() runs at poweredOn and starts them.
    for p in dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] { adopt(p) }
  }

  func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
    delegate?.linkEvent()
    guard enabled else { return }
    links[p.identifier]?.connected()
  }

  func centralManager(
    _ central: CBCentralManager, connectionEventDidOccur event: CBConnectionEvent, for p: CBPeripheral
  ) {
    delegate?.linkEvent()
    guard event == .peerConnected, links[p.identifier] == nil, enabled else { return }
    use(p)
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
    delegate?.linkEvent()
    queue.asyncAfter(deadline: .now() + Self.retryDelay) { [weak self] in
      guard let self, self.enabled, self.links[p.identifier] != nil, p.state == .disconnected else { return }
      self.manager?.connect(p, options: nil)
    }
  }

  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
    delegate?.linkEvent()
    guard let link = links[p.identifier] else { return }
    link.lost()
    guard enabled, central.state == .poweredOn else { return }
    delegate?.link(link, state: .connecting)
    central.connect(p, options: nil)
  }
}
