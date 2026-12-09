import MediaPlayer
#if os(iOS)
import AVFoundation
import Flutter
#else
import FlutterMacOS
#endif

final class MediaRemoteChannelGlitch {
  static let shared = MediaRemoteChannelGlitch()
  private var channel: FlutterMethodChannel?
  private var targets: [(MPRemoteCommand, Any)] = []
  private var routeObserver: NSObjectProtocol?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "glitch/media_remote", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "update":
        self?.update(call.arguments as? [String: Any] ?? [:])
        result(nil)
      case "clear":
        self?.clear()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func send(_ method: String) {
    DispatchQueue.main.async { self.channel?.invokeMethod(method, arguments: nil) }
  }

  private func update(_ arguments: [String: Any]) {
    if targets.isEmpty { register() }
    let playing = arguments["playing"] as? Bool ?? false
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = [
      MPMediaItemPropertyTitle: arguments["title"] as? String ?? "",
      MPMediaItemPropertyArtist: arguments["series"] as? String ?? "",
      MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
    ]
    center.playbackState = playing ? .playing : .paused
  }

  private func register() {
    let center = MPRemoteCommandCenter.shared()
    for (command, method) in [
      (center.playCommand, "play"), (center.pauseCommand, "pause"),
      (center.togglePlayPauseCommand, "toggle"),
    ] {
      targets.append((command, command.addTarget { [weak self] _ in
        self?.send(method)
        return .success
      }))
    }
    #if os(iOS)
    routeObserver = NotificationCenter.default.addObserver(
      forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
    ) { [weak self] note in
      let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
        .flatMap(AVAudioSession.RouteChangeReason.init)
      if reason == .oldDeviceUnavailable { self?.send("pause") }
    }
    #endif
  }

  private func clear() {
    for (command, target) in targets { command.removeTarget(target) }
    targets = []
    if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
    routeObserver = nil
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = nil
    center.playbackState = .stopped
  }
}
