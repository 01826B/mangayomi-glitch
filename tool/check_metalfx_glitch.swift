import Foundation
import CoreGraphics
import ImageIO

@main
struct CheckMetalFXGlitch {
  static func main() throws {
    guard MetalFXImageGlitch.supported else {
      print("SKIP: MetalFX unsupported on this GPU/OS")
      exit(77)
    }
    for (width, height) in [(1301, 1801), (17, 20001), (1, 1)] {
      try check(width: width, height: height)
    }
  }

  static func check(width: Int, height: Int) throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let source = directory.appendingPathComponent("input.png").path
    let target = directory.appendingPathComponent("output.png").path
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
      for x in 0..<width {
        let i = (y * width + x) * 4
        bytes[i] = x < width / 2 ? 220 : 30
        bytes[i + 1] = y < height / 2 ? 50 : 210
        bytes[i + 2] = 80
      }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let input = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
                        decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let writer = CGImageDestinationCreateWithURL(URL(fileURLWithPath: source) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, input, nil)
    precondition(CGImageDestinationFinalize(writer))
    let start = Date()
    precondition(MetalFXImageGlitch.run(source: source, target: target, limit: 4_000_000, proceed: { true }) == 1)
    let decoded = CGImageSourceCreateWithURL(URL(fileURLWithPath: target) as CFURL, nil)!
    let output = CGImageSourceCreateImageAtIndex(decoded, 0, nil)!
    precondition(output.width == width * 2 && output.height == height * 2)
    let context = CGContext(data: nil, width: output.width, height: output.height, bitsPerComponent: 8, bytesPerRow: output.width * 4,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(output, in: CGRect(x: 0, y: 0, width: output.width, height: output.height))
    let actual = context.data!.assumingMemoryBound(to: UInt8.self)
    for y in Set([20, 800, 1023, 1024, 1025, height - 10].map { max(0, min(height - 1, $0)) }) {
      for x in Set([20, 700, 1023, 1024, 1025, width - 10].map { max(0, min(width - 1, $0)) }) {
        for c in 0..<4 {
          let expected = Int(bytes[(y * width + x) * 4 + c])
          let value = Int(actual[(y * 2 * output.width + x * 2) * 4 + c])
          precondition(abs(expected - value) < 12, "orientation/seam/color \(x),\(y) channel \(c): \(value) != \(expected)")
        }
      }
    }
    let saved = try Data(contentsOf: URL(fileURLWithPath: target))
    precondition(MetalFXImageGlitch.run(source: source, target: target, limit: 0, proceed: { true }) == -2)
    precondition(MetalFXImageGlitch.run(source: source, target: target, limit: 4_000_000, proceed: { false }) == 0)
    var checks = 0
    precondition(MetalFXImageGlitch.run(source: source, target: target, limit: 4_000_000, proceed: {
      checks += 1; return checks < 3
    }) == 0)
    let after = try Data(contentsOf: URL(fileURLWithPath: target))
    precondition(after == saved)
    let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    precondition(files.count == 2)
    print("PASS: \(width)×\(height) actual GPU 2×, odd dimensions, tile seams, orientation/color, size limit, cancellation preserves output (\(Date().timeIntervalSince(start))s)")
  }
}
