import Foundation
import CoreGraphics
import ImageIO

@main
struct CheckCoreMLGlitch {
  static func main() throws {
    CoreMLUpscaleGlitch.directory = URL(fileURLWithPath: CommandLine.arguments[1])
    for model in ["waifu2x", "realesrgan", "realcugan", "janai-span", "waifu2x"] {
      guard CoreMLUpscaleGlitch.supported(model) else {
        print("SKIP: \(model) unsupported on this OS")
        exit(77)
      }
      for (width, height) in [(1301, 901), (17, 3001), (1, 1)] {
        try check(model: model, width: width, height: height)
      }
    }
    precondition(CoreMLUpscaleGlitch.run(model: "absent", source: "/nonexistent", target: "/nonexistent", limit: 1, proceed: { true }) == -3)
  }

  static func check(model: String, width: Int, height: Int) throws {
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
        bytes[i] = UInt8(40 + 180 * x / max(width, 512))
        bytes[i + 1] = UInt8(40 + 180 * y / max(height, 512))
        bytes[i + 2] = 128
      }
    }
    let provider = CGDataProvider(data: Data(bytes) as CFData)!
    let input = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                        decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    let writer = CGImageDestinationCreateWithURL(URL(fileURLWithPath: source) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(writer, input, nil)
    precondition(CGImageDestinationFinalize(writer))
    let start = Date()
    let status = CoreMLUpscaleGlitch.run(model: model, source: source, target: target, limit: 4_000_000, proceed: { true })
    precondition(status == 1, "\(model) \(width)x\(height): status \(status)")
    let elapsed = Date().timeIntervalSince(start)
    let decoded = CGImageSourceCreateWithURL(URL(fileURLWithPath: target) as CFURL, nil)!
    let output = CGImageSourceCreateImageAtIndex(decoded, 0, nil)!
    precondition(output.width == width * 2 && output.height == height * 2)
    let context = CGContext(data: nil, width: output.width, height: output.height, bitsPerComponent: 8, bytesPerRow: output.width * 4,
                            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.draw(output, in: CGRect(x: 0, y: 0, width: output.width, height: output.height))
    let actual = context.data!.assumingMemoryBound(to: UInt8.self)
    var worst = 0, seam = 0, place = ""
    for y in 0..<output.height {
      for x in 0..<output.width {
        let o = (y * output.width + x) * 4
        for c in 0..<3 {
          let expected = Int(bytes[((y / 2) * width + x / 2) * 4 + c])
          if abs(expected - Int(actual[o + c])) > worst { place = "(\(x),\(y)) c\(c) \(actual[o + c]) vs \(expected)" }
          worst = max(worst, abs(expected - Int(actual[o + c])))
          if x > 0 { seam = max(seam, abs(Int(actual[o + c]) - Int(actual[o - 4 + c]))) }
          if y > 0 { seam = max(seam, abs(Int(actual[o + c]) - Int(actual[o - output.width * 4 + c]))) }
        }
      }
    }
    precondition(worst <= 24, "\(model) \(width)x\(height): output drifts from the gradient by \(worst) at \(place)")
    precondition(seam <= 12, "\(model) \(width)x\(height): neighbouring pixels differ by \(seam), a tile seam")
    precondition(CoreMLUpscaleGlitch.run(model: model, source: source, target: target, limit: 0, proceed: { true }) == -2)
    precondition(CoreMLUpscaleGlitch.run(model: model, source: source, target: target, limit: 4_000_000, proceed: { false }) == 0)
    print("\(model) \(width)x\(height): \(String(format: "%.2f", elapsed)) s, max drift \(worst), max step \(seam)")
  }
}
