import Foundation
import CoreGraphics
import Metal
#if canImport(MetalFX)
import MetalFX
#endif

enum MetalFXImageGlitch {
  static var supported: Bool {
    #if canImport(MetalFX)
    guard #available(iOS 16, macOS 13, *), let device = MTLCreateSystemDefaultDevice() else { return false }
    return MTLFXSpatialScalerDescriptor.supportsDevice(device)
    #else
    return false
    #endif
  }

  static func run(source: String, target: String, limit: Int, proceed: () -> Bool) -> Int {
    #if canImport(MetalFX)
    guard #available(iOS 16, macOS 13, *),
          let device = MTLCreateSystemDefaultDevice(),
          MTLFXSpatialScalerDescriptor.supportsDevice(device) else { return -3 }
    guard proceed() else { return 0 }
    let decoded = UpscaleBitmapGlitch.decode(source, limit: limit)
    guard let pixels = decoded.bitmap else { return decoded.status == -1 ? -3 : decoded.status }
    let width = pixels.width, height = pixels.height
    guard let image = pixels.makeImage(),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let result = UpscaleBitmapGlitch.context(width: width * 2, height: height * 2),
          let queue = device.makeCommandQueue() else { return -1 }
    let tile = 1024, overlap = 16
    for y in stride(from: 0, to: height, by: tile) {
      for x in stride(from: 0, to: width, by: tile) {
        guard proceed() else { return 0 }
        let ok: Bool = autoreleasepool {
          let w = min(tile, width - x), h = min(tile, height - y)
          let left = max(0, x - overlap), top = max(0, y - overlap)
          let right = min(width, x + w + overlap), bottom = min(height, y + h + overlap)
          guard let crop = image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top)),
                let scaled = scale(crop, device: device, queue: queue, space: space),
                let center = scaled.cropping(to: CGRect(x: (x - left) * 2, y: (y - top) * 2, width: w * 2, height: h * 2)) else { return false }
          result.draw(center, in: CGRect(x: x * 2, y: (height - y - h) * 2, width: w * 2, height: h * 2))
          return true
        }
        if !ok { return -1 }
      }
    }
    guard proceed() else { return 0 }
    return UpscaleBitmapGlitch.write(result, to: target, proceed: proceed)
    #else
    return -3
    #endif
  }

  #if canImport(MetalFX)
  @available(iOS 16, macOS 13, *)
  private static func scale(_ image: CGImage, device: MTLDevice, queue: MTLCommandQueue, space: CGColorSpace) -> CGImage? {
    let w = image.width, h = image.height
    guard let pixels = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                 space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let bytes = pixels.data else { return nil }
    pixels.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let descriptor = MTLFXSpatialScalerDescriptor()
    descriptor.inputWidth = w; descriptor.inputHeight = h
    descriptor.outputWidth = w * 2; descriptor.outputHeight = h * 2
    descriptor.colorTextureFormat = .rgba8Unorm
    descriptor.outputTextureFormat = .rgba8Unorm
    descriptor.colorProcessingMode = .perceptual
    guard let scaler = descriptor.makeSpatialScaler(device: device) else { return nil }
    let texture = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
    texture.storageMode = .private
    texture.usage = scaler.colorTextureUsage
    guard let color = device.makeTexture(descriptor: texture),
          let upload = device.makeBuffer(bytes: bytes, length: w * h * 4, options: .storageModeShared) else { return nil }
    texture.width = w * 2; texture.height = h * 2
    texture.storageMode = .private
    texture.usage = scaler.outputTextureUsage
    guard let output = device.makeTexture(descriptor: texture),
          let readback = device.makeBuffer(length: w * h * 16, options: .storageModeShared),
          let command = queue.makeCommandBuffer() else { return nil }
    guard let copy = command.makeBlitCommandEncoder() else { return nil }
    copy.copy(from: upload, sourceOffset: 0, sourceBytesPerRow: w * 4, sourceBytesPerImage: w * h * 4,
              sourceSize: MTLSize(width: w, height: h, depth: 1), to: color, destinationSlice: 0,
              destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
    copy.endEncoding()
    scaler.colorTexture = color; scaler.outputTexture = output
    scaler.encode(commandBuffer: command)
    guard let blit = command.makeBlitCommandEncoder() else { return nil }
    blit.copy(from: output, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
              sourceSize: MTLSize(width: w * 2, height: h * 2, depth: 1), to: readback,
              destinationOffset: 0, destinationBytesPerRow: w * 8, destinationBytesPerImage: w * h * 16)
    blit.endEncoding()
    command.commit(); command.waitUntilCompleted()
    guard command.status == .completed,
          let provider = CGDataProvider(data: Data(bytes: readback.contents(), count: w * h * 16) as CFData) else { return nil }
    return CGImage(width: w * 2, height: h * 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 8,
                   space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
  }
  #endif
}
