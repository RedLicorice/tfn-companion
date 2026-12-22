import Flutter
import UIKit

/// Binds the pigeon API to `TfnLink.shared` for one Flutter engine.
public class TfnLinkPlugin: NSObject, FlutterPlugin, LinkHostApi {
  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = TfnLinkPlugin()
    let events = LinkEventsApi(binaryMessenger: registrar.messenger())
    LinkHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: plugin)
    registrar.publish(plugin)
    TfnLink.shared.activate()
    TfnLink.shared.attach { status in
      Task { @MainActor in try? await events.onStatus(status: status) }
    }
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    TfnLink.shared.detach()
  }

  func status() throws -> LinkStatus { TfnLink.shared.status }

  func settings() throws -> LinkSettings { TfnLink.shared.settings }

  func setSettings(settings: LinkSettings) throws {
    do {
      try TfnLink.shared.save(settings)
    } catch SettingsError.vpnPrefixes(let message) {
      throw PigeonError(code: "vpn_prefixes", message: message, details: nil)
    }
  }

  func proxyPort() throws -> Int64 {
    do {
      return Int64(try TfnLink.shared.proxyPort())
    } catch SessionError.noRelay {
      throw PigeonError(code: "no_relay", message: "The relay is not running.", details: nil)
    }
  }
}
