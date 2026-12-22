import AVFAudio
import Foundation

/// "Stay live": a silent, mixable audio session that keeps the app running in the background so data the far
/// side sends unasked reaches the pebble at once. iOS may refuse to start it from the background; then it stays
/// off until the next foreground event.
final class Live {
  private(set) var running = false
  private var wanted = false
  private let engine = AVAudioEngine()
  private let player = AVAudioPlayerNode()
  private var interruption: NSObjectProtocol?

  init(queue: DispatchQueue) {
    engine.attach(player)
    interruption = NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
    ) { [weak self] note in
      let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
        .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
      guard type == .ended else { return }
      queue.async {
        guard let self, self.wanted else { return }
        self.running = false
        self.start()
      }
    }
  }

  /// Starts or stops the session; returns whether it runs.
  @discardableResult
  func set(wanted: Bool) -> Bool {
    self.wanted = wanted
    if wanted { start() } else { stop() }
    return running
  }

  private func start() {
    guard !running else { return }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.playback, options: [.mixWithOthers])
      try session.setActive(true)
      let format = engine.mainMixerNode.outputFormat(forBus: 0)
      engine.connect(player, to: engine.mainMixerNode, format: format)
      guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(format.sampleRate))
      else { return }
      silence.frameLength = silence.frameCapacity
      for ch in 0..<Int(format.channelCount) {
        silence.floatChannelData?[ch].update(repeating: 0, count: Int(silence.frameLength))
      }
      try engine.start()
      player.scheduleBuffer(silence, at: nil, options: .loops)
      player.play()
      running = true
    } catch {
      running = false
    }
  }

  private func stop() {
    guard running else { return }
    player.stop()
    engine.stop()
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    running = false
  }
}
