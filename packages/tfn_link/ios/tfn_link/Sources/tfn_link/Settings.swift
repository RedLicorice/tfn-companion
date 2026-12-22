import Foundation
import TfnCore

/// The link's settings, saved in `UserDefaults` so background relaunches use them without the UI.
struct StoredSettings: Codable, Equatable {
  var relayEnabled = true
  var internet = true
  var lan = true
  var vpn = true
  /// Extra VPN prefixes, comma-separated IPv4 CIDRs.
  var vpnPrefixes = ""
  var stayLive = false
}

enum SettingsError: Error {
  case vpnPrefixes(String)
}

final class SettingsStore {
  private static let key = "link.settings"
  private let defaults: UserDefaults
  private(set) var value: StoredSettings

  init(defaults: UserDefaults) {
    self.defaults = defaults
    value =
      defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(StoredSettings.self, from: $0) }
      ?? StoredSettings()
  }

  /// Saves s; with invalid VPN prefixes throws `SettingsError.vpnPrefixes` and keeps the previous value.
  func save(_ s: StoredSettings) throws {
    if let message = Self.prefixError(s.vpnPrefixes) { throw SettingsError.vpnPrefixes(message) }
    defaults.set(try JSONEncoder().encode(s), forKey: Self.key)
    value = s
  }

  /// Why csv is not a list of IPv4 CIDRs, nil when it is: the Go core's own rule (`ValidatePrefixes`).
  static func prefixError(_ csv: String) -> String? {
    var error: NSError?
    if TfncoreValidatePrefixes(csv, &error) { return nil }
    return error?.localizedDescription ?? "\(csv) is not a list of IPv4 prefixes like 10.8.0.0/24"
  }
}

extension StoredSettings {
  init(_ s: LinkSettings) {
    self.init(
      relayEnabled: s.relayEnabled, internet: s.internet, lan: s.lan, vpn: s.vpn, vpnPrefixes: s.vpnPrefixes,
      stayLive: s.stayLive)
  }

  var pigeon: LinkSettings {
    LinkSettings(
      relayEnabled: relayEnabled, internet: internet, lan: lan, vpn: vpn, vpnPrefixes: vpnPrefixes,
      stayLive: stayLive)
  }
}
