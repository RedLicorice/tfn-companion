import Flutter
import UIKit

/// Binds the pigeon API to `TfnLink.shared` for one Flutter engine.
public class TfnLinkPlugin: NSObject, FlutterPlugin, LinkHostApi {
  private var delivery: Task<Void, Never>?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = TfnLinkPlugin()
    LinkHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: plugin)
    registrar.publish(plugin)
    TfnLink.shared.activate()
    plugin.startDelivery(LinkEventsApi(binaryMessenger: registrar.messenger()))
  }

  /// Statuses are whole snapshots: one task sends them in order, and only the newest waits while one is in flight.
  private func startDelivery(_ events: LinkEventsApi) {
    let (stream, continuation) = AsyncStream.makeStream(of: LinkStatus.self, bufferingPolicy: .bufferingNewest(1))
    TfnLink.shared.attach { continuation.yield($0) }
    delivery = Task { @MainActor in
      for await status in stream {
        try? await events.onStatus(status: status)
      }
    }
  }

  public func detachFromEngine(for registrar: FlutterPluginRegistrar) {
    TfnLink.shared.detach()
    delivery?.cancel()
    delivery = nil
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

  func forget(id: String) throws { TfnLink.shared.forget(id) }

  func proxyPort(id: String) throws -> Int64 {
    do {
      return Int64(try TfnLink.shared.proxyPort(id))
    } catch SessionError.noRelay {
      throw PigeonError(code: "no_relay", message: "The relay is not running.", details: nil)
    }
  }
}
