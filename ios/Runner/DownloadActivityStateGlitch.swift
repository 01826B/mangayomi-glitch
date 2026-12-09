import Foundation

struct DownloadActivityStateGlitch: Codable, Hashable {
  enum Phase: String, Codable { case transferring, ready, failed }
  var title: String
  var subtitle: String? = nil
  var completed: Int
  var total: Int
  var chapters: Int
  var phase: Phase
  var partial: Double? = nil
  var waiting: Int? = nil
  var failures: Int? = nil
  var preparing: Int? = nil
  var requiresForeground: Bool? = nil
  var batchProgress: Double? = nil
  var chaptersDone: Int? = nil
  var chaptersTotal: Int? = nil
  var overall: Double? = nil

  static let appName = "Mangayomi Glitch"

  struct Batch {
    var title: String
    var series: String? = nil
    var order: Int = 0
    var completed: Int
    var total: Int
    var failed: Bool
    var partial: Double = 0
    var waiting: Int = 0
    var failures: Int = 0
    var finished: Bool { failed || completed >= total }
  }

  static func summarize(_ batches: [Batch]) -> Self? {
    guard !batches.isEmpty else { return nil }
    let total = batches.reduce(0) { $0 + max(0, $1.total) }
    let completed = batches.reduce(0) { $0 + min(max(0, $1.completed), max(0, $1.total)) }
    let terminal = batches.allSatisfy(\.finished)
    let failed = batches.contains { $0.failed }
    let ordered = batches.enumerated().sorted {
      $0.element.order != $1.element.order ? $0.element.order < $1.element.order : $0.offset < $1.offset
    }.map(\.element)
    let current = ordered.first { !$0.finished } ?? ordered[0]
    let series = current.series?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return Self(title: bounded(series.isEmpty ? current.title : series),
      subtitle: series.isEmpty ? nil : bounded(current.title),
      completed: completed, total: total, chapters: batches.count,
      phase: terminal ? (failed ? .failed : .ready) : .transferring,
      partial: batches.reduce(0) { $0 + max(0, $1.partial) },
      waiting: batches.reduce(0) { $0 + $1.waiting },
      failures: batches.reduce(0) { $0 + $1.failures },
      batchProgress: batches.reduce(0) { sum, batch in
        guard batch.total > 0 else { return sum }
        return sum + min(1, max(0, (Double(batch.completed) + max(0, batch.partial)) / Double(batch.total)))
      })
  }

  static func includingQueue(_ state: Self?, done: Int, total: Int) -> Self? {
    guard var result = state, total > 0 else { return state }
    result.chaptersDone = min(max(0, done), total)
    result.chaptersTotal = total
    result.overall = min(1, max(0, (Double(result.chaptersDone!) + (result.batchProgress ?? 0)) / Double(total)))
    return result
  }

  static func includingPreparation(_ state: Self?, count: Int, requiresForeground: Bool) -> Self? {
    guard count > 0 else { return state }
    var result = state ?? Self(title: appName, completed: 0, total: 0, chapters: 0, phase: .transferring)
    result.chapters += count
    result.phase = .transferring
    result.preparing = count
    result.requiresForeground = requiresForeground
    return result
  }

  static func bounded(_ text: String) -> String {
    var result = ""
    for character in text.prefix(160) {
      guard result.utf8.count + String(character).utf8.count <= 512 else { break }
      result.append(character)
    }
    return result
  }

  var fraction: Double {
    let cap = phase == .ready ? 1.0 : 0.999
    if let overall { return min(cap, max(0, overall)) }
    guard total > 0 else { return 0 }
    let value = (Double(completed) + max(0, partial ?? 0)) / Double(total)
    return min(cap, max(0, value))
  }

  var percent: Int { Int((fraction * 100).rounded(.down)) }

  var countText: String {
    if let chaptersDone, let chaptersTotal { return "\(chaptersDone)/\(chaptersTotal)" }
    return "\(completed)/\(total)"
  }
}
