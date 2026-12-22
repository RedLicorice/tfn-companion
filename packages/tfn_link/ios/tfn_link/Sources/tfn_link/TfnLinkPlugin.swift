import Flutter
import UIKit

/// Binds the pigeon API to `TfnLink.shared`.
public class TfnLinkPlugin: NSObject, FlutterPlugin, LinkHostApi {
  private var events: LinkEventsApi?

  public static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = TfnLinkPlugin()
    plugin.events = LinkEventsApi(binaryMessenger: registrar.messenger())
    LinkHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: plugin)
    registrar.publish(plugin)
  }

  func status() throws -> LinkStatus { TfnLink.shared.status }

  func settings() throws -> LinkSettings { TfnLink.shared.settings }

  func setSettings(settings: LinkSettings) throws {}

  func proxyPort() throws -> Int64 {
    throw PigeonError(code: "no_relay", message: "The relay is not running.", details: nil)
  }
}
