import Foundation
#if os(iOS)
import Flutter
import UIKit
#else
import FlutterMacOS
#endif

final class MetalFXChannelGlitch {
  static let shared = MetalFXChannelGlitch()

  private let queue = DispatchQueue(label: "glitch.metalfx", qos: .userInitiated)
  private let condition = NSCondition()
  private var paused = false
  private var foreground = true
  #if os(iOS)
  private var observers: [NSObjectProtocol] = []
  #endif
  private var jobs: Set<Int> = []

  func attach(_ messenger: FlutterBinaryMessenger) {
    #if os(iOS)
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    condition.lock(); foreground = UIApplication.shared.applicationState == .active; condition.unlock()
    observers = [
      NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [self] _ in
        condition.lock(); foreground = false; condition.unlock()
      },
      NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [self] _ in
        condition.lock(); foreground = true; condition.broadcast(); condition.unlock()
      }
    ]
    #endif
    let channel = FlutterMethodChannel(name: "glitch/image_metalfx", binaryMessenger: messenger)
    channel.setMethodCallHandler { [self] call, result in
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "supported":
        if let model = args["model"] as? String { result(CoreMLUpscaleGlitch.supported(model)) } else { result(MetalFXImageGlitch.supported) }
      case "pause":
        condition.lock(); paused = args["paused"] as? Bool ?? false
        condition.broadcast(); condition.unlock(); result(nil)
      case "cancel":
        condition.lock()
        if let id = args["id"] as? Int { jobs.remove(id) }
        condition.broadcast(); condition.unlock(); result(nil)
      case "run":
        guard let id = args["id"] as? Int, let source = args["source"] as? String,
              let target = args["target"] as? String, let limit = args["limit"] as? Int else {
          result(-1); return
        }
        condition.lock(); jobs.insert(id); condition.unlock()
        queue.async { [self] in
          let proceed = {
            self.condition.lock(); defer { self.condition.unlock() }
            while (self.paused || !self.foreground) && self.jobs.contains(id) { self.condition.wait() }
            return self.jobs.contains(id)
          }
          let status = autoreleasepool {
            if let model = args["model"] as? String {
              guard let directory = args["dir"] as? String else { return -3 }
              CoreMLUpscaleGlitch.directory = URL(fileURLWithPath: directory)
              return CoreMLUpscaleGlitch.run(model: model, source: source, target: target, limit: limit, ane: args["ane"] as? Bool ?? true, proceed: proceed)
            }
            return MetalFXImageGlitch.run(source: source, target: target, limit: limit, proceed: proceed)
          }
          condition.lock(); jobs.remove(id); condition.unlock()
          DispatchQueue.main.async { result(status) }
        }
      default: result(FlutterMethodNotImplemented)
      }
    }
  }
}
