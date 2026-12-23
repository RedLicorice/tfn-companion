import Foundation

/// The Bluetooth identifiers of the boards the app has used, in the order it met them. Saved in `UserDefaults` so a
/// background relaunch reconnects without the UI.
final class SavedPebbles {
  private static let key = "link.pebbles"
  /// Up to v0.1.0 the app knew a single pebble.
  private static let singleKey = "link.pebble"

  private let defaults: UserDefaults
  private(set) var ids: [UUID]

  init(defaults: UserDefaults) {
    self.defaults = defaults
    let saved = defaults.stringArray(forKey: Self.key) ?? defaults.string(forKey: Self.singleKey).map { [$0] } ?? []
    ids = saved.compactMap(UUID.init(uuidString:))
  }

  func add(_ id: UUID) {
    guard !ids.contains(id) else { return }
    ids.append(id)
    save()
  }

  func remove(_ id: UUID) {
    ids.removeAll { $0 == id }
    save()
  }

  private func save() {
    defaults.set(ids.map(\.uuidString), forKey: Self.key)
    defaults.removeObject(forKey: Self.singleKey)
  }
}
