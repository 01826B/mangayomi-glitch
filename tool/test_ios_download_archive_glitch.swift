import Foundation

@main
struct ArchiveCheck {
  static func main() throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    let destination = URL(fileURLWithPath: CommandLine.arguments[2])
    var entries: [BackgroundDownloadArchiveGlitch.Entry] = []
    for index in 1...3 {
      let file = directory.appendingPathComponent(String(format: "%04d.jpg", index))
      let bytes = Data((0..<(index * 70000)).map { UInt8(($0 * 31 + index) & 0xff) })
      try! bytes.write(to: file)
      entries.append(.init(name: file.lastPathComponent, file: file))
    }
    entries.append(.init(name: "ComicInfo.xml", data: Data("<ComicInfo><Title>t</Title></ComicInfo>".utf8)))
    try! FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data("old".utf8).write(to: destination)
    try! BackgroundDownloadArchiveGlitch.write(entries, to: destination)
    precondition(!FileManager.default.fileExists(atPath: destination.path + ".glitch-part"))
    do {
      try BackgroundDownloadArchiveGlitch.write([.init(name: "missing.jpg", file: directory.appendingPathComponent("missing.jpg"))],
        to: destination.deletingLastPathComponent().appendingPathComponent("broken.cbz"))
      preconditionFailure("missing input must fail")
    } catch {}
    precondition(!FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().appendingPathComponent("broken.cbz").path))
    precondition(!FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().appendingPathComponent("broken.cbz.glitch-part").path))
    print("archive written")

  }
}
