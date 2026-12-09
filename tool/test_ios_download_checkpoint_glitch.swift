import Foundation

@main struct CheckpointTest {
  static func main() {
    let worker = DispatchQueue(label: "checkpoint.test")
    let flushed = DispatchSemaphore(value: 0)
    var writes = [Set<String>]()
    var fail = false
    var failures = 0
    let checkpoint = BackgroundDownloadCheckpointGlitch(queue: worker, write: { ids in
      if fail { throw NSError(domain: "disk full", code: 1) }
      writes.append(ids)
      flushed.signal()
    }, failed: { _, _ in failures += 1 })
    worker.sync {
      for _ in 0..<100 { checkpoint.mark("chapter") }
      checkpoint.mark("second")
    }
    precondition(flushed.wait(timeout: .now() + 2) == .success)
    worker.sync {
      precondition(writes == [Set(["chapter", "second"])])
      checkpoint.mark("terminal")
      checkpoint.saved("terminal")
      checkpoint.flush()
      precondition(writes.count == 1)
      fail = true
      checkpoint.mark("retry")
      checkpoint.flush()
      precondition(failures == 1 && writes.count == 1)
      fail = false
      checkpoint.flush()
      precondition(writes.last == Set(["retry"]))
      checkpoint.mark("background")
      checkpoint.flush()
      precondition(writes.last == Set(["background"]))
    }
    Thread.sleep(forTimeInterval: 0.2)
    worker.sync { precondition(writes.count == 3) }
    print("PASS: completion bursts coalesce; terminal writes supersede; failures retry; background flush is immediate")
  }
}
