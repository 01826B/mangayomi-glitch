import UIKit
import SwiftUI
import Flutter

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
  static var chapters: Int { argument("--chapters") ?? 40 }
  static var pagesPerChapter: Int { argument("--pages") ?? 500 }
  static func argument(_ name: String) -> Int? {
    guard let at = CommandLine.arguments.firstIndex(of: name), at + 1 < CommandLine.arguments.count else { return nil }
    return Int(CommandLine.arguments[at + 1])
  }
  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    _ = BackgroundDownloadsGlitch.shared
    return true
  }
  func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
    if !BackgroundDownloadsGlitch.shared.handleEvents(identifier, completion: completionHandler) { completionHandler() }
  }
  var started = false
  var timer: Timer?
  var lastTick = Date()
  var longestTick: TimeInterval = 0
  var root: String { NSHomeDirectory() + "/Documents/" }
  func write(_ name: String, _ value: String) { try? value.write(toFile: root + name, atomically: true, encoding: .utf8) }
  func registered(_ manager: BackgroundDownloadsGlitch) async -> (Int, Int) {
    await Task.detached {
      var registered = 0, done = 0
      for chapter in 0..<Self.chapters {
        let state = manager.status("w\(chapter)")
        registered += state?["registered"] as? Int ?? 0
        done += state?["done"] as? Int ?? 0
      }
      return (registered, done)
    }.value
  }
  func run() {
    guard !started else { return }
    started = true
    lastTick = Date()
    timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in
      self.longestTick = max(self.longestTick, Date().timeIntervalSince(self.lastTick))
      self.lastTick = Date()
    }
    Task { @MainActor in
      do {
        let manager = BackgroundDownloadsGlitch.shared
        let total = Self.chapters * Self.pagesPerChapter
        let seed = CommandLine.arguments.contains("--seed")
        let start = Date()
        if seed {
          for chapter in 0..<Self.chapters {
            let pages = (0..<Self.pagesPerChapter).map { index in
              ["url": "http://127.0.0.1:18744/w-\(chapter)-\(index)", "fileName": root + "w\(chapter)/\(index)",
               "headers": ["X-Glitch-Test": "present"]] as [String: Any]
            }
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
              manager.enqueue("w\(chapter)", ["title": "w\(chapter)", "series": "Window", "pages": pages]) { result in
                if let error = result as? FlutterError { continuation.resume(throwing: NSError(domain: error.code, code: 1)) }
                else { continuation.resume() }
              }
            }
          }
          var count = (0, 0)
          for _ in 0..<1200 {
            count = await registered(manager)
            if count.0 >= total { break }
            try await Task.sleep(nanoseconds: 100_000_000)
          }
          let seconds = Date().timeIntervalSince(start)
          guard count.0 >= total else { throw NSError(domain: "Only \(count.0)/\(total) registered after \(seconds)s", code: 1) }
          write("seeded.txt", String(format: "registered %d in %.1fs; longest main gap %.3fs; done so far %d", count.0, seconds, longestTick, count.1))
          return
        }
        var count = (0, 0)
        for _ in 0..<1200 {
          count = await registered(manager)
          if count.0 >= total { break }
          try await Task.sleep(nanoseconds: 100_000_000)
        }
        NSLog("[WindowHarness] restored registered=%d done=%d in %.1fs", count.0, count.1, Date().timeIntervalSince(start))
        let restore = Date().timeIntervalSince(start)
        guard count.0 >= total else { throw NSError(domain: "Only \(count.0)/\(total) owned after restore \(restore)s", code: 2) }
        var lastLog = Date()
        for _ in 0..<18000 {
          count = await registered(manager)
          if count.1 >= total { break }
          if Date().timeIntervalSince(lastLog) >= 10 {
            lastLog = Date()
            NSLog("[WindowHarness] progress registered=%d done=%d", count.0, count.1)
          }
          try await Task.sleep(nanoseconds: 100_000_000)
        }
        let finish = Date().timeIntervalSince(start)
        guard count.1 >= total else { throw NSError(domain: "Only \(count.1)/\(total) done after \(finish)s", code: 3) }
        guard longestTick < 0.5 else { throw NSError(domain: "Main queue stalled for \(longestTick)s", code: 4) }
        let (data, _) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:18744/stats")!)
        let requests = try JSONSerialization.jsonObject(with: data) as! [String: Int]
        let duplicates = requests.filter { $0.key.hasPrefix("/w-") && $0.value != 1 }.count
        let missing = requests.filter { $0.key.hasPrefix("/w-") }.count < total ? total - requests.filter { $0.key.hasPrefix("/w-") }.count : 0
        guard duplicates <= max(8, total / 50) else { throw NSError(domain: "\(duplicates) pages transferred more than once", code: 5) }
        for chapter in 0..<Self.chapters where manager.status("w\(chapter)")?["state"] as? String != "complete" {
          throw NSError(domain: "chapter w\(chapter) not complete: \(manager.status("w\(chapter)") ?? [:])", code: 6)
        }
        write("result.txt", String(format: "passed; restore %.1fs; all done %.1fs after relaunch; longest main gap %.3fs; refetched after kill %d; missing-from-server %d", restore, finish, longestTick, duplicates, missing))
      } catch {
        write("result.txt", "failed: \(error)")
      }
    }
  }
}

@objc(SceneDelegate)
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    guard let scene = scene as? UIWindowScene else { return }
    window = UIWindow(windowScene: scene)
    window?.rootViewController = UIHostingController(rootView: Text("window harness"))
    window?.makeKeyAndVisible()
  }
  func sceneDidBecomeActive(_ scene: UIScene) { (UIApplication.shared.delegate as? AppDelegate)?.run() }
}
