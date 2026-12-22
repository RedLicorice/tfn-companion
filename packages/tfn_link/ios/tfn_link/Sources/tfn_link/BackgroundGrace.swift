import UIKit

/// After each Bluetooth event in the background, keeps the app running up to 25 s more (one background task,
/// ended by a one-shot work item that each event re-arms). Main thread only.
final class BackgroundGrace {
  private static let grace: TimeInterval = 25
  private var task: UIBackgroundTaskIdentifier = .invalid
  private var end: DispatchWorkItem?

  func touch() {
    guard UIApplication.shared.applicationState == .background else { return }
    if task == .invalid {
      task = UIApplication.shared.beginBackgroundTask(withName: "pebble link") { [weak self] in self?.finish() }
    }
    end?.cancel()
    let item = DispatchWorkItem { [weak self] in self?.finish() }
    end = item
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.grace, execute: item)
  }

  private func finish() {
    end?.cancel()
    end = nil
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}
