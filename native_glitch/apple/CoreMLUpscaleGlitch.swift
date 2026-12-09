import Accelerate
import CoreGraphics
import CoreML
import Foundation
import ImageIO

enum UpscaleBitmapGlitch {
  static func context(width: Int, height: Int) -> CGContext? {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                     space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
  }

  static func decode(_ source: String, limit: Int) -> (status: Int, bitmap: CGContext?) {
    guard let input = CGImageSourceCreateWithURL(URL(fileURLWithPath: source) as CFURL, nil),
          let properties = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? Int,
          let height = properties[kCGImagePropertyPixelHeight] as? Int else { return (-1, nil) }
    guard width > 0, height > 0, width <= limit / height else { return (-2, nil) }
    guard let image = CGImageSourceCreateImageAtIndex(input, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
          let bitmap = context(width: width, height: height) else { return (-1, nil) }
    bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return (1, bitmap)
  }

  static func write(_ bitmap: CGContext, to target: String, proceed: () -> Bool) -> Int {
    let temporary = target + "." + UUID().uuidString + ".part"
    defer { try? FileManager.default.removeItem(atPath: temporary) }
    guard let image = bitmap.makeImage(),
          let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: temporary) as CFURL, "public.jpeg" as CFString, 1, nil) else { return -1 }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return -1 }
    guard proceed() else { return 0 }
    return rename(temporary, target) == 0 ? 1 : -1
  }
}

enum CoreMLUpscaleGlitch {
  struct Spec {
    let tile: Int
    let shrink: Int
    let border: Int
    let reflect: Bool
    var gaps = 0
    var pad: Int { shrink + border }
    var stride: Int { tile - 2 * pad }
  }

  static let specs: [String: Spec] = [
    "janai-span": Spec(tile: 256, shrink: 0, border: 21, reflect: false),
    "waifu2x": Spec(tile: 256, shrink: 7, border: 0, reflect: true),
    "realesrgan": Spec(tile: 256, shrink: 0, border: 20, reflect: false),
    "realcugan": Spec(tile: 256, shrink: 18, border: 0, reflect: true, gaps: 384),
  ]
  static var directory: URL?
  private static let lock = NSLock()
  private static var models: [String: MLModel] = [:]
  private static var loadedModel: String?

  static func supported(_ name: String) -> Bool {
    guard #available(iOS 16, macOS 13, *) else { return false }
    guard let spec = specs[name], modelURL(name) != nil else { return false }
    return spec.gaps == 0 || modelURL(name + "-stats") != nil
  }

  private static func modelURL(_ name: String) -> URL? {
    guard let url = directory?.appendingPathComponent("\(name).mlmodelc") else { return nil }
    return FileManager.default.fileExists(atPath: url.path) ? url : nil
  }

  @available(iOS 16, macOS 13, *)
  private static func model(_ name: String, ane: Bool) -> MLModel? {
    lock.lock(); defer { lock.unlock() }
    let base = name.hasSuffix("-stats") ? String(name.dropLast(6)) : name
    let key = "\(directory?.path ?? "")#\(base)#\(ane)"
    if loadedModel != key {
      models.removeAll()
      loadedModel = key
    }
    if let loaded = models[name] { return loaded }
    guard let url = modelURL(name) else { return nil }
    let configuration = MLModelConfiguration()
    configuration.computeUnits = ane ? .all : .cpuAndGPU
    guard let loaded = try? MLModel(contentsOf: url, configuration: configuration) else { return nil }
    models[name] = loaded
    return loaded
  }

  static func run(model name: String, source: String, target: String, limit: Int, ane: Bool = true, proceed: () -> Bool) -> Int {
    guard #available(iOS 16, macOS 13, *), let spec = specs[name], modelURL(name) != nil else { return -3 }
    guard let model = model(name, ane: ane) else { return -1 }
    let stats = spec.gaps > 0 ? self.model(name + "-stats", ane: ane) : nil
    guard spec.gaps == 0 || stats != nil else { return -1 }
    guard proceed() else { return 0 }
    let decoded = UpscaleBitmapGlitch.decode(source, limit: limit)
    guard let pixels = decoded.bitmap else { return decoded.status }
    let width = pixels.width, height = pixels.height
    guard let result = UpscaleBitmapGlitch.context(width: width * 2, height: height * 2),
          let rgba = pixels.data?.assumingMemoryBound(to: UInt8.self),
          let out = result.data?.assumingMemoryBound(to: UInt8.self) else { return -1 }
    let tile = spec.tile, pad = spec.pad, stride = spec.stride
    let plane = tile * tile
    guard let array = try? MLMultiArray(shape: [1, 3, tile, tile] as [NSNumber], dataType: .float32),
          let gaps = try? MLMultiArray(shape: [1, max(spec.gaps, 1)] as [NSNumber], dataType: .float32),
          let feature = try? MLDictionaryFeatureProvider(dictionary: spec.gaps > 0
            ? ["image": MLFeatureValue(multiArray: array), "gaps": MLFeatureValue(multiArray: gaps)]
            : ["image": MLFeatureValue(multiArray: array)]) else { return -1 }
    let data = array.dataPointer.assumingMemoryBound(to: Float.self)
    let sums = gaps.dataPointer.assumingMemoryBound(to: Float.self)
    func index(_ value: Int, _ length: Int) -> Int {
      if spec.reflect {
        if length == 1 { return 0 }
        let period = (length - 1) * 2
        let wrapped = ((value % period) + period) % period
        return min(wrapped, period - wrapped)
      }
      return min(max(value, 0), length - 1)
    }
    var edge = [UInt8](repeating: 0, count: tile * 4)
    var columns = [Int](repeating: 0, count: tile)
    func load(_ x: Int, _ y: Int) {
      let inside = x - pad >= 0 && x - pad + tile <= width
      if !inside { for tx in 0..<tile { columns[tx] = index(x - pad + tx, width) * 4 } }
      for ty in 0..<tile {
        let row = rgba + index(y - pad + ty, height) * width * 4
        let target = data + ty * tile
        if inside {
          let start = row + (x - pad) * 4
          for c in 0..<3 { vDSP_vfltu8(start + c, 4, target + c * plane, 1, vDSP_Length(tile)) }
        } else {
          for tx in 0..<tile {
            let p = columns[tx]
            edge[tx * 4] = row[p]; edge[tx * 4 + 1] = row[p + 1]; edge[tx * 4 + 2] = row[p + 2]
          }
          edge.withUnsafeBufferPointer { bytes in
            for c in 0..<3 { vDSP_vfltu8(bytes.baseAddress! + c, 4, target + c * plane, 1, vDSP_Length(tile)) }
          }
        }
      }
      var unit: Float = 255
      vDSP_vsdiv(data, 1, &unit, data, 1, vDSP_Length(3 * plane))
    }
    if let stats = stats {
      var totals = [Double](repeating: 0, count: spec.gaps)
      var tiles = 0
      for y in Swift.stride(from: 0, to: height, by: stride) {
        for x in Swift.stride(from: 0, to: width, by: stride) {
          guard proceed() else { return 0 }
          load(x, y)
          let done: Bool = autoreleasepool {
            guard let means = (try? stats.prediction(from: feature))?.featureValue(for: "gaps")?.multiArrayValue,
                  means.count == spec.gaps, means.dataType == .float32 else { return false }
            let values = means.dataPointer.assumingMemoryBound(to: Float.self)
            let step = means.strides[1].intValue
            for i in 0..<spec.gaps { totals[i] += Double(values[i * step]) }
            tiles += 1
            return true
          }
          if !done { return -1 }
        }
      }
      for i in 0..<spec.gaps { sums[i] = Float(totals[i] / Double(max(tiles, 1))) }
    }
    let side = (tile - 2 * spec.shrink) * 2
    let offset = spec.border * 2
    var scaled = [Float](repeating: 0, count: stride * 2)
    for y in Swift.stride(from: 0, to: height, by: stride) {
      for x in Swift.stride(from: 0, to: width, by: stride) {
        guard proceed() else { return 0 }
        load(x, y)
        let done: Bool = autoreleasepool {
          guard let output = (try? model.prediction(from: feature))?.featureValue(for: "upscaled")?.multiArrayValue,
                output.dataType == .float32, output.shape.count == 4, output.shape[1].intValue == 3,
                output.shape[2].intValue == side, output.shape[3].intValue == side else { return false }
          let values = output.dataPointer.assumingMemoryBound(to: Float.self)
          let strides = output.strides.map { $0.intValue }
          let (sc, sh, sw) = (strides[1], strides[2], strides[3])
          let keepW = min(stride, width - x) * 2, keepH = min(stride, height - y) * 2
          var unit: Float = 255, low: Float = 0
          for oy in 0..<keepH {
            let from = values + (oy + offset) * sh + offset * sw
            let to = out + ((y * 2 + oy) * width * 2 + x * 2) * 4
            for c in 0..<3 {
              vDSP_vsmul(from + c * sc, sw, &unit, &scaled, 1, vDSP_Length(keepW))
              vDSP_vclip(scaled, 1, &low, &unit, &scaled, 1, vDSP_Length(keepW))
              vDSP_vfixru8(scaled, 1, to + c, 4, vDSP_Length(keepW))
            }
          }
          return true
        }
        if !done { return -1 }
      }
    }
    guard proceed() else { return 0 }
    return UpscaleBitmapGlitch.write(result, to: target, proceed: proceed)
  }
}
