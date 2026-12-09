import Foundation

@main
struct DownloadPathTestsGlitch {
  static func main() throws {
    let manager = FileManager.default
    let base = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? manager.removeItem(at: base) }
    let home = base.appendingPathComponent("container")
    let alias = base.appendingPathComponent("alias")
    let outside = base.appendingPathComponent("container-other")
    try manager.createDirectory(at: home.appendingPathComponent("Documents"), withIntermediateDirectories: true)
    try manager.createDirectory(at: outside, withIntermediateDirectories: true)
    try manager.createSymbolicLink(at: alias, withDestinationURL: home)
    try manager.createSymbolicLink(at: home.appendingPathComponent("escape"), withDestinationURL: outside)
    let relative = "/Documents/만화 제목/0001"
    let canonical = BackgroundDownloadPathGlitch.resolve(home.path + relative, home: home.path)!
    precondition(BackgroundDownloadPathGlitch.resolve(alias.path + relative, home: home.path) == canonical)
    precondition(BackgroundDownloadPathGlitch.resolve(home.path + relative, home: alias.path) == canonical)
    if home.path.hasPrefix("/var/") {
      precondition(BackgroundDownloadPathGlitch.resolve("/private" + home.path + relative, home: home.path) == canonical)
    }
    let output = URL(fileURLWithPath: canonical)
    try manager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data([1, 2, 3]).write(to: output)
    let aliasData = try Data(contentsOf: URL(fileURLWithPath: alias.path + relative))
    precondition(aliasData == Data([1, 2, 3]))
    precondition(BackgroundDownloadPathGlitch.resolve(home.path + "/Documents/../Documents/0001", home: home.path) == nil)
    for path in [outside.path + "/0001", home.path + "/../container-other/0001",
                 home.path + "/escape/0001", home.path, "relative/0001", home.path + "/bad\0name"] {
      precondition(BackgroundDownloadPathGlitch.resolve(path, home: home.path) == nil, path)
    }
    let stored = BackgroundDownloadPathGlitch.relative(canonical, home: home.path)
    precondition(stored == "Documents/만화 제목/0001")
    let oldPath = "/var/mobile/Containers/Data/Application/AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE/Documents/만화 제목/0001"
    precondition(BackgroundDownloadPathGlitch.restore(oldPath, relative: stored, home: home.path) == canonical)
    precondition(BackgroundDownloadPathGlitch.restore(oldPath, relative: nil, home: home.path) == canonical)
    precondition(BackgroundDownloadPathGlitch.restore(oldPath, relative: "../outside", home: home.path) == nil)
    precondition(BackgroundDownloadPathGlitch.restore(oldPath, relative: "escape/0001", home: home.path) == nil)
    precondition(BackgroundDownloadPathGlitch.restore("/arbitrary/Documents/file", relative: nil, home: home.path) == nil)
    print("iOS download paths: aliases, missing files, Unicode, traversal and symlink boundaries passed")
  }
}
