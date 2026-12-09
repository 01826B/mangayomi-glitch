import Foundation

struct BackgroundDownloadStoreGlitch<Value: Codable> {
  let directory: URL
  let legacy: URL
  private struct Record: Codable { let id: String; let value: Value }

  private func file(_ id: String) -> URL {
    let name = Data(id.utf8).base64EncodedString()
      .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-")
    return directory.appendingPathComponent(name + ".json")
  }

  func load() throws -> [String: Value] {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    if FileManager.default.fileExists(atPath: legacy.path) {
      if let values = try? JSONDecoder().decode([String: Value].self, from: Data(contentsOf: legacy)) {
        for (id, value) in values where !FileManager.default.fileExists(atPath: file(id).path) {
          try put(id, value)
        }
        let backup = legacy.appendingPathExtension("migrated")
        if FileManager.default.fileExists(atPath: backup.path) {
          try FileManager.default.removeItem(at: legacy)
        } else {
          try FileManager.default.moveItem(at: legacy, to: backup)
        }
      } else {
        NSLog("[GlitchDownloads] unreadable legacy manifest retained")
      }
    }
    var values: [String: Value] = [:]
    for file in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      where file.pathExtension == "json" {
      do {
        let record = try JSONDecoder().decode(Record.self, from: Data(contentsOf: file))
        values[record.id] = record.value
      } catch {
        NSLog("[GlitchDownloads] unreadable chapter record: %@", file.lastPathComponent)
      }
    }
    return values
  }

  func put(_ id: String, _ value: Value) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONEncoder().encode(Record(id: id, value: value)).write(to: file(id),
      options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  func remove(_ id: String) throws {
    let url = file(id)
    if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
  }
}

final class BackgroundDownloadCheckpointGlitch {
  private let queue: DispatchQueue
  private let write: (Set<String>) throws -> Void
  private let failed: (Set<String>, Error) -> Void
  private var dirty = Set<String>()
  private var scheduled: DispatchWorkItem?

  init(queue: DispatchQueue, write: @escaping (Set<String>) throws -> Void,
       failed: @escaping (Set<String>, Error) -> Void) {
    self.queue = queue
    self.write = write
    self.failed = failed
  }

  func saved(_ id: String) { dirty.remove(id) }

  func mark(_ id: String) {
    dirty.insert(id)
    guard scheduled == nil else { return }
    let work = DispatchWorkItem { [weak self] in self?.flush() }
    scheduled = work
    queue.asyncAfter(deadline: .now() + 0.1, execute: work)
  }

  func flush() {
    scheduled?.cancel()
    scheduled = nil
    let ids = dirty
    guard !ids.isEmpty else { return }
    do {
      try write(ids)
      dirty.subtract(ids)
    } catch { failed(dirty, error) }
  }
}
