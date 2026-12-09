import Foundation

@main
struct DownloadActivityChecksGlitch {
  static func main() throws {
    typealias State = DownloadActivityStateGlitch
    precondition(State.summarize([]) == nil)
    let first = State.Batch(title: "회차 1", completed: 75, total: 100, failed: false)
    let second = State.Batch(title: "회차 2", completed: 0, total: 50, failed: false)
    let downloading = State.summarize([first, second])!
    precondition(downloading.completed == 75 && downloading.total == 150)
    precondition(downloading.fraction == 0.5 && downloading.chapters == 2)
    precondition(downloading.phase == .transferring)
    let finished = State.Batch(title: "회차 1", completed: 100, total: 100, failed: false)
    precondition(State.summarize([finished, second])!.phase == .transferring)
    precondition(State.summarize([finished])!.phase == .ready)
    let failed = State.Batch(title: "회차 2", completed: 4, total: 50, failed: true)
    precondition(State.summarize([finished, failed])!.phase == .failed)
    precondition(State.summarize([first, failed])!.phase == .transferring)
    let partial = State.summarize([.init(title: "resume", completed: 8, total: 10,
      failed: false, partial: 0.5, waiting: 1, failures: 1)])!
    precondition(partial.fraction == 0.85 && partial.waiting == 1 && partial.failures == 1)
    precondition(partial.percent == 85 && partial.subtitle == nil && partial.title == "resume")
    let queued = State.summarize([
      .init(title: "3화", series: "작품 B", order: 2, completed: 0, total: 10, failed: false),
      .init(title: "1화", series: "작품 A", order: 0, completed: 10, total: 10, failed: false),
      .init(title: "2화", series: " 작품 A ", order: 1, completed: 4, total: 10, failed: false),
    ])!
    precondition(queued.title == "작품 A" && queued.subtitle == "2화" && queued.chapters == 3)
    precondition(queued.phase == .transferring && queued.completed == 14 && queued.total == 30)
    let allDone = State.summarize([
      .init(title: "1화", series: "작품 A", order: 0, completed: 10, total: 10, failed: false),
      .init(title: "2화", series: "", order: 1, completed: 10, total: 10, failed: false),
    ])!
    precondition(allDone.phase == .ready && allDone.title == "작품 A" && allDone.subtitle == "1화")
    precondition(State.summarize([.init(title: "2화", series: "", completed: 1, total: 10, failed: false)])!.subtitle == nil)
    let session = State.includingQueue(State.summarize([
      .init(title: "a", completed: 10, total: 10, failed: false),
      .init(title: "b", completed: 5, total: 10, failed: false),
    ]), done: 1, total: 4)!
    precondition(abs(session.overall! - 0.625) < 0.0001 && session.countText == "1/4" && session.percent == 62)
    precondition(State.includingQueue(nil, done: 1, total: 4) == nil)
    precondition(State.summarize([first])!.countText == "75/100")
    let legacy = try JSONDecoder().decode(State.self, from: Data(#"{"title":"old","completed":1,"total":2,"chapters":1,"phase":"transferring"}"#.utf8))
    precondition(legacy.overall == nil && legacy.countText == "1/2")
    let old = Data(#"{"title":"old","completed":1,"total":2,"chapters":1,"phase":"transferring"}"#.utf8)
    let restored = try JSONDecoder().decode(State.self, from: old)
    precondition(restored.fraction == 0.5 && restored.waiting == nil)
    precondition(BackgroundDownloadRetryGlitch.shouldRetry(attempts: 0, status: 503))
    precondition(BackgroundDownloadRetryGlitch.shouldRetry(attempts: 1, status: 429))
    precondition(!BackgroundDownloadRetryGlitch.shouldRetry(attempts: 2, status: 503))
    precondition(!BackgroundDownloadRetryGlitch.shouldRetry(attempts: 0, status: 403))
    precondition(BackgroundDownloadRetryGlitch.shouldRetry(attempts: 0,
      error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNetworkConnectionLost)))
    precondition(!BackgroundDownloadRetryGlitch.shouldRetry(attempts: 0,
      error: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
    precondition(BackgroundDownloadRetryGlitch.delay(attempts: 0, retryAfter: nil) == 2)
    precondition(BackgroundDownloadRetryGlitch.delay(attempts: 1, retryAfter: " 1 ") == 4)
    precondition(BackgroundDownloadRetryGlitch.delay(attempts: 0, retryAfter: "30") == 30)
    precondition(BackgroundDownloadRetryGlitch.delay(attempts: 0, retryAfter: "900") == 60)
    precondition(BackgroundDownloadRetryGlitch.delay(attempts: 0, retryAfter: "Thu, 01 Jan 2026 00:00:00 GMT") == 2)
    let preparing = State.includingPreparation(nil, count: 3, requiresForeground: false)!
    precondition(preparing.phase == .transferring && preparing.preparing == 3 && preparing.fraction == 0)
    let readyState = State.summarize([.init(title: "one", completed: 1, total: 1, failed: false)])!
    let stillPreparing = State.includingPreparation(readyState, count: 2, requiresForeground: true)!
    precondition(stillPreparing.phase == .transferring && stillPreparing.chapters == 3 && stillPreparing.requiresForeground == true)
    precondition(stillPreparing.fraction < 1)
    precondition(State.includingPreparation(readyState, count: 0, requiresForeground: false)!.phase == .ready)
    let long = State.summarize([
      .init(
        title: String(repeating: "👨‍👩‍👧한글", count: 500),
        series: String(repeating: "시리즈🙂", count: 400),
        completed: 101, total: 100, failed: false)
    ])!
    precondition(!long.title.isEmpty && long.title.utf8.count <= 512 && long.fraction == 1)
    precondition(long.subtitle!.utf8.count <= 512 && long.subtitle!.hasPrefix("👨‍👩‍👧한글"))
    let data = try JSONEncoder().encode(long)
    precondition(data.count < 4096)
    let decoded = try JSONDecoder().decode(State.self, from: data)
    precondition(decoded == long)
    print("PASS: aggregate progress, terminal states, cancellation, Unicode payload and round-trip")
  }
}
