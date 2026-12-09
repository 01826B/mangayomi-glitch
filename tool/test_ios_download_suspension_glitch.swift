import UIKit
import SwiftUI
import Flutter

@main
class AppDelegate: UIResponder, UIApplicationDelegate {
  func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String, completionHandler: @escaping () -> Void) {
    if !BackgroundDownloadsGlitch.shared.handleEvents(identifier, completion: completionHandler) { completionHandler() }
  }
  var started = false
  func run() {
    guard !started else { return }
    started = true
    Task { @MainActor in
      do {
        let manager = BackgroundDownloadsGlitch.shared
        let root = NSHomeDirectory() + "/Documents/"
        func page(_ route: String, _ name: String) -> [String: Any] {
          ["url": "http://127.0.0.1:18744/" + route, "fileName": root + name,
           "headers": ["X-Glitch-Test": "present"]]
        }
        func enqueue(_ id: String, _ pages: [[String: Any]], archive: [String: Any]? = nil) async throws {
          try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var args: [String: Any] = ["title": id, "series": "Harness", "pages": pages, "wifiOnly": true, "generation": 41]
            if let archive { args["archive"] = archive }
            manager.enqueue(id, args) { result in
              if let error = result as? FlutterError {
                continuation.resume(throwing: NSError(domain: error.code, code: 1))
              } else { continuation.resume() }
            }
          }
        }
        func wait(_ condition: () -> Bool) async throws {
          for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 100_000_000)
          }
          throw NSError(domain: "Harness timeout", code: 1)
        }
        try FileManager.default.createDirectory(atPath: root + "one", withIntermediateDirectories: true)
        let cachedURL = "http://127.0.0.1:18744/cached"
        let cached = URL(fileURLWithPath: root + "cached.tmp")
        try Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!.write(to: cached)
        try BackgroundDownloadFileGlitch.publish(cached, path: root + "one/0003", url: cachedURL, kind: "image",
          response: HTTPURLResponse(url: URL(string: cachedURL)!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        try await enqueue("one", [page("slow-one", "one/0001"), page("slow-one-b", "one/0002"), page("cached", "one/0003")],
          archive: ["path": root + "one.cbz", "directory": root + "one", "comicInfo": "<ComicInfo><Series>Harness</Series></ComicInfo>"])
        try await enqueue("two", [page("slow-two", "0002")])
        try await Task.sleep(nanoseconds: 500_000_000)
        try "ready".write(toFile: root + "ready.txt", atomically: true, encoding: .utf8)
        try await wait {
          (manager.status("one")?["state"] as? String) == "complete" && (manager.status("two")?["state"] as? String) == "complete"
        }
        guard FileManager.default.fileExists(atPath: root + "one.cbz"), !FileManager.default.fileExists(atPath: root + "one"),
              (manager.status("one")?["archive"] as? Bool) == true, manager.status("two")?["done"] as? Int == 1 else {
          throw NSError(domain: "Archive or page directory state is wrong", code: 2)
        }
        let archive = try Data(contentsOf: URL(fileURLWithPath: root + "one.cbz"))
        guard archive.count > 2 * 1024 * 1024, archive.starts(with: [0x50, 0x4b, 0x03, 0x04]) else {
          throw NSError(domain: "Archive content is wrong", code: 3)
        }
        guard manager.status("one")?["generation"] as? Int64 == 41 else {
          throw NSError(domain: "Generation not preserved", code: 4)
        }
        try await enqueue("expired", [page("forbidden", "expired")])
        try await wait { manager.status("expired")?["state"] as? String == "failed" }
        guard manager.status("expired")?["httpStatus"] as? Int == 403 else {
          throw NSError(domain: "HTTP status not preserved", code: 5)
        }
        try "passed".write(toFile: root + "result.txt", atomically: true, encoding: .utf8)
      } catch {
        try? "failed: \(error)".write(toFile: NSHomeDirectory() + "/Documents/result.txt", atomically: true, encoding: .utf8)
      }
    }
  }
}

@objc(SceneDelegate)
class SceneDelegate: UIResponder, UIWindowSceneDelegate {
  var window: UIWindow?
  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    guard let scene = scene as? UIWindowScene else { return }
    let sample = DownloadActivityStateGlitch(title: "아주 긴 작품 제목과 회차명이 포함된 다운로드 표시 확인", completed: 99999, total: 100000, chapters: 25, phase: .transferring, waiting: 3)
    let preview = VStack(spacing: 30) {
      DownloadActivityContentGlitch(state: sample, stale: false)
        .frame(width: 300).background(.black).clipShape(RoundedRectangle(cornerRadius: 36))
      VStack {
        HStack { Image(systemName: "arrow.down.circle"); Spacer(); DownloadActivityCountGlitch(state: sample) }.padding(.horizontal, 24)
        DownloadActivityContentGlitch(state: sample, stale: false, island: true)
      }.padding(.top, 16).frame(width: 300).background(.black).clipShape(RoundedRectangle(cornerRadius: 36))
    }.foregroundStyle(.white).environment(\.dynamicTypeSize, .xxxLarge)
    window = UIWindow(windowScene: scene)
    window?.rootViewController = UIHostingController(rootView: preview)
    window?.makeKeyAndVisible()
  }
  func sceneDidBecomeActive(_ scene: UIScene) { (UIApplication.shared.delegate as? AppDelegate)?.run() }
}
