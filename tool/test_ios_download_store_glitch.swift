import Foundation

@main struct StoreTests {
  static func main() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let legacy = root.appendingPathComponent("legacy.json")
    let directory = root.appendingPathComponent("records")
    let store = BackgroundDownloadStoreGlitch<[String: Int]>(directory: directory, legacy: legacy)
    let original = Dictionary(uniqueKeysWithValues: (0..<1000).map { (String($0), ["done": $0]) })
    try JSONEncoder().encode(original).write(to: legacy)
    try store.put("0", ["done": 9999])
    let migrated = try store.load()
    precondition(migrated.count == 1000 && migrated["0"]?["done"] == 9999)
    precondition(FileManager.default.fileExists(atPath: legacy.appendingPathExtension("migrated").path))
    precondition(!FileManager.default.fileExists(atPath: legacy.path))
    let before = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .map { ($0, try! Data(contentsOf: $0)) }
    try store.put("5", ["done": 1001])
    let changed = before.filter { (try? Data(contentsOf: $0.0)) != $0.1 }
    precondition(changed.count == 1)
    try Data("broken".utf8).write(to: changed[0].0)
    let recovered = try store.load()
    precondition(recovered.count == 999 && recovered["6"]?["done"] == 6)
    let damaged = try Data(contentsOf: changed[0].0)
    precondition(damaged == Data("broken".utf8))
    try store.put("../../outside", ["done": 1])
    precondition(!FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("outside").path))
    try store.remove("../../outside")
    try store.remove("missing")
    try store.remove("6")
    try Data("invalid legacy".utf8).write(to: legacy)
    let final = try store.load()
    precondition(final["6"] == nil)
    print("PASS: 1000-record migration, interrupted migration, isolated writes/corruption, safe keys, deletion")
  }
}
