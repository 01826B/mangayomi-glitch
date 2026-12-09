import Foundation
import Darwin

enum BackgroundDownloadPathGlitch {
  static func resolve(_ path: String, home: String = NSHomeDirectory()) -> String? {
    guard path.hasPrefix("/"), !path.contains("\0"),
          !path.split(separator: "/").contains("..") else { return nil }
    guard let root = canonical(home), let file = canonical(path) else { return nil }
    let parent = root.pathComponents
    let child = file.pathComponents
    guard child.count > parent.count,
          Array(child.prefix(parent.count)) == parent else { return nil }
    return file.path
  }

  static func relative(_ path: String, home: String = NSHomeDirectory()) -> String? {
    guard let file = resolve(path, home: home), let root = canonical(home)?.path else { return nil }
    return String(file.dropFirst(root.count + 1))
  }

  static func restore(_ path: String, relative: String?, home: String = NSHomeDirectory()) -> String? {
    if let relative {
      guard !relative.hasPrefix("/") else { return nil }
      return resolve(home + "/" + relative, home: home)
    }
    if let current = resolve(path, home: home) { return current }
    let pattern = #"/Containers/Data/Application/[0-9A-Fa-f-]{36}/((?:Documents|Library|tmp)/.+)$"#
    guard let expression = try? NSRegularExpression(pattern: pattern),
          let match = expression.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)),
          let range = Range(match.range(at: 1), in: path) else { return nil }
    return resolve(home + "/" + path[range], home: home)
  }

  private static func canonical(_ path: String) -> URL? {
    var ancestor = URL(fileURLWithPath: path)
    var suffix: [String] = []
    while true {
      if let resolved = realpath(ancestor.path, nil) {
        defer { free(resolved) }
        var result = URL(fileURLWithPath: String(cString: resolved))
        for component in suffix.reversed() { result.appendPathComponent(component) }
        return result
      }
      guard errno == ENOENT, ancestor.path != "/" else { return nil }
      suffix.append(ancestor.lastPathComponent)
      ancestor.deleteLastPathComponent()
    }
  }
}
