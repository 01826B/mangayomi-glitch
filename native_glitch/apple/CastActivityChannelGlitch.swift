import ActivityKit
import Flutter
import UIKit

final class CastActivityChannelGlitch {
  static let shared = CastActivityChannelGlitch()
  private var started = Date()

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "glitch/cast_activity", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard #available(iOS 16.2, *), let self else {
        result(nil)
        return
      }
      switch call.method {
      case "start":
        let arguments = call.arguments as? [String: Any] ?? [:]
        Task { @MainActor in
          await self.start(title: arguments["title"] as? String ?? "", route: arguments["route"] as? String ?? "")
          result(nil)
        }
      case "end":
        Task { @MainActor in
          await self.end()
          result(nil)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @available(iOS 16.2, *)
  @MainActor private func start(title: String, route: String) async {
    let activities = Activity<CastActivityAttributesGlitch>.activities
    if activities.isEmpty { started = Date() }
    let state = CastActivityAttributesGlitch.ContentState(title: title, route: route, started: started)
    let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(4 * 3600))
    if let activity = activities.first {
      await activity.update(content)
      for duplicate in activities.dropFirst() {
        await duplicate.end(nil, dismissalPolicy: .immediate)
      }
      return
    }
    guard UIApplication.shared.applicationState == .active,
          ActivityAuthorizationInfo().areActivitiesEnabled else { return }
    do {
      _ = try Activity.request(attributes: CastActivityAttributesGlitch(identifier: UUID().uuidString),
        content: content, pushType: nil)
    } catch {
      NSLog("[GlitchCast] Live Activity unavailable: %@", String(describing: error))
    }
  }

  @available(iOS 16.2, *)
  @MainActor private func end() async {
    for activity in Activity<CastActivityAttributesGlitch>.activities {
      await activity.end(nil, dismissalPolicy: .immediate)
    }
  }
}
