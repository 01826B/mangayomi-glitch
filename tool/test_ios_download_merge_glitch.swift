import CommonCrypto
import Foundation

@main
struct MergeCheck {
  static func seal(_ data: Data, key: Data, iv: Data) -> Data {
    var output = Data(count: data.count + kCCBlockSizeAES128)
    var moved = 0
    let capacity = output.count
    let status = output.withUnsafeMutableBytes { target in
      data.withUnsafeBytes { source in
        key.withUnsafeBytes { keyBytes in
          iv.withUnsafeBytes { ivBytes in
            CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
              keyBytes.baseAddress, key.count, ivBytes.baseAddress, source.baseAddress, data.count,
              target.baseAddress, capacity, &moved)
          }
        }
      }
    }
    precondition(status == kCCSuccess)
    output.count = moved
    return output
  }

  static func main() throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let output = directory.appendingPathComponent("out/episode.mp4").path
    let key = Data((1...16).map { UInt8($0) })
    var expected = Data()
    var segments: [BackgroundDownloadMergeGlitch.Segment] = []
    for index in 0..<5 {
      let plain = Data((0..<(40000 + index * 17)).map { UInt8(($0 * 13 + index) & 0xff) })
      expected.append(plain)
      var iv = Data(count: 16)
      iv[15] = UInt8(index)
      if index == 2 {
        let name = "TS_\(index + 1).ts"
        try plain.write(to: directory.appendingPathComponent(name))
        segments.append(.init(name: name))
      } else {
        let name = "TS_\(index + 1).ts.raw"
        try seal(plain, key: key, iv: iv).write(to: directory.appendingPathComponent(name))
        segments.append(.init(name: name, key: key.base64EncodedString(), iv: iv.base64EncodedString()))
      }
    }
    try BackgroundDownloadMergeGlitch.write(segments, directory: directory.path, to: output)
    let merged = try Data(contentsOf: URL(fileURLWithPath: output))
    precondition(merged == expected)
    precondition(!FileManager.default.fileExists(atPath: output + ".glitch-part"))
    try Data("old".utf8).write(to: URL(fileURLWithPath: output))
    try BackgroundDownloadMergeGlitch.write(segments, directory: directory.path, to: output)
    let again = try Data(contentsOf: URL(fileURLWithPath: output))
    precondition(again == expected)
    let broken = directory.appendingPathComponent("out/broken.mp4").path
    do {
      try BackgroundDownloadMergeGlitch.write(segments + [.init(name: "missing.ts")], directory: directory.path, to: broken)
      preconditionFailure("a missing segment must fail")
    } catch {}
    precondition(!FileManager.default.fileExists(atPath: broken))
    precondition(!FileManager.default.fileExists(atPath: broken + ".glitch-part"))
    do {
      try BackgroundDownloadMergeGlitch.write([.init(name: "TS_1.ts.raw", key: "AAAA", iv: "AAAA")],
        directory: directory.path, to: broken)
      preconditionFailure("a malformed key must fail")
    } catch {}
    precondition(!FileManager.default.fileExists(atPath: broken))
    print("PASS: segments decrypt and merge in order; plain segments pass through; failures leave no output")
  }
}
