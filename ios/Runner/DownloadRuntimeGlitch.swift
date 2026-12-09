import BackgroundTasks
import UIKit

final class DownloadRuntimeGlitch {
  static let shared = DownloadRuntimeGlitch()
  private let identifier = (Bundle.main.bundleIdentifier ?? "me.espr.mangayomi") + ".downloads.continued"
  private var registered = false
  private var submitted = false
  private var expired = false
  private var taskStorage: AnyObject?
  private var fallback: UIBackgroundTaskIdentifier = .invalid
  private var remaining = 0
  private var total = 0
  private var owners: [String: (remaining: Int, total: Int)] = [:]
  private var startedAt = Date()
  var changed: ((Bool) -> Void)?
  var active: Bool { taskStorage != nil || fallback != .invalid }
  private var korean: Bool { Locale.preferredLanguages.first?.hasPrefix("ko") == true }
  private var title: String { korean ? "회차 처리" : "Processing chapters" }

  func update(remaining: Int, total: Int, owner: String = "downloads") {
    dispatchPrecondition(condition: .onQueue(.main))
    if remaining > 0 { owners[owner] = (remaining, max(remaining, total)) }
    else { owners.removeValue(forKey: owner) }
    self.remaining = owners.values.reduce(0) { $0 + $1.remaining }
    self.total = max(self.total, owners.values.reduce(0) { $0 + $1.total })
    guard self.remaining > 0 else { end(); return }
    let foreground = UIApplication.shared.applicationState == .active
    if foreground { expired = false }
    guard !expired else { return }
    if fallback == .invalid && foreground {
      fallback = UIApplication.shared.beginBackgroundTask(withName: "Glitch download preparation") { [weak self] in
        guard let self else { return }
        if self.taskStorage == nil { self.expired = true }
        self.endFallback()
      }
      if fallback != .invalid { startedAt = Date(); changed?(true) }
    }
    if #available(iOS 26.0, *), taskStorage == nil, !submitted, foreground {
      submit()
    }
    report()
  }

  func end() {
    dispatchPrecondition(condition: .onQueue(.main))
    remaining = 0
    owners.removeAll()
    expired = false
    cancelPending()
    complete(reason: "prepared")
    total = 0
    endFallback()
  }

  func register() {
    guard #available(iOS 26.0, *), !registered else { return }
    registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] task in
      guard let self, let task = task as? BGContinuedProcessingTask else { return }
      guard self.submitted, self.remaining > 0 else {
        task.setTaskCompleted(success: false)
        return
      }
      self.submitted = false
      self.expired = false
      self.taskStorage = task
      self.startedAt = Date()
      task.expirationHandler = { [weak self, weak task] in
        DispatchQueue.main.async {
          guard let self, let task, self.taskStorage === task else { return }
          self.expired = true
          self.complete(reason: "expired")
          self.endFallback()
        }
      }
      self.report()
      NSLog("[GlitchDownloads] preparation runtime started; remaining=%d", self.remaining)
      self.changed?(true)
    }
    if !registered { NSLog("[GlitchDownloads] continued task identifier is not permitted") }
  }

  @available(iOS 26.0, *)
  private func submit() {
    register()
    guard registered else { return }
    let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title,
      subtitle: korean ? "다운로드·번역 처리 중" : "Preparing downloads and translations")
    request.strategy = .queue
    do {
      submitted = true
      try BGTaskScheduler.shared.submit(request)
    } catch {
      submitted = false
      NSLog("[GlitchDownloads] preparation runtime unavailable: %@", error.localizedDescription)
    }
  }

  private func cancelPending() {
    if #available(iOS 26.0, *), submitted {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
    }
    submitted = false
  }

  private func report() {
    guard #available(iOS 26.0, *), let task = taskStorage as? BGContinuedProcessingTask else { return }
    let done = max(0, total - remaining)
    let subtitle = korean ? "\(done)/\(total) 회차 처리" : "\(done)/\(total) chapters processed"
    if task.subtitle != subtitle { task.updateTitle(title, subtitle: subtitle) }
    task.progress.totalUnitCount = Int64(max(1, total))
    task.progress.completedUnitCount = Int64(min(done, max(0, total - 1)))
  }

  private func complete(reason: String) {
    guard #available(iOS 26.0, *), let task = taskStorage as? BGContinuedProcessingTask else { return }
    NSLog("[GlitchDownloads] preparation runtime ended; reason=%@ remaining=%d elapsed=%.1f",
      reason, remaining, Date().timeIntervalSince(startedAt))
    taskStorage = nil
    task.expirationHandler = nil
    if remaining > 0 {
      task.updateTitle(title, subtitle: korean ? "나머지 \(remaining)회차는 앱을 열면 준비됩니다" : "\(remaining) chapters resume in the app")
    } else {
      task.progress.completedUnitCount = task.progress.totalUnitCount
    }
    task.setTaskCompleted(success: remaining == 0)
    if fallback == .invalid { changed?(false) }
  }

  private func endFallback() {
    guard fallback != .invalid else { return }
    UIApplication.shared.endBackgroundTask(fallback)
    fallback = .invalid
    if taskStorage == nil { changed?(false) }
  }
}
