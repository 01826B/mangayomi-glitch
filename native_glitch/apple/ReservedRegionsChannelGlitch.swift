import Flutter
import UIKit

final class ReservedRegionsChannelGlitch {
  static let shared = ReservedRegionsChannelGlitch()
  private var channel: FlutterMethodChannel?
  private var regionsView: ReservedRegionsViewGlitch?

  func attach(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "glitch/reserved_regions", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "list" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.list() ?? [])
    }
    self.channel = channel
  }

  private func list() -> [[String: Double]] {
    guard #available(iOS 27.1, *) else { return [] }
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap { $0.windows }
      .first { $0.isKeyWindow }
    guard let view = window?.rootViewController?.view else { return [] }
    if regionsView?.superview !== view {
      regionsView?.removeFromSuperview()
      let regionsView = ReservedRegionsViewGlitch(frame: view.bounds)
      regionsView.isUserInteractionEnabled = false
      regionsView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      regionsView.changed = { [weak self] regions in
        self?.channel?.invokeMethod("changed", arguments: regions)
      }
      view.addSubview(regionsView)
      self.regionsView = regionsView
    }
    return regionsView?.read() ?? []
  }
}

private final class ReservedRegionsViewGlitch: UIView {
  var changed: (([[String: Double]]) -> Void)?
  private var previous: [[String: Double]] = []

  override func layoutSubviews() {
    super.layoutSubviews()
    let regions = read()
    if regions != previous {
      previous = regions
      changed?(regions)
    }
  }

  func read() -> [[String: Double]] {
    guard #available(iOS 27.1, *) else { return [] }
    return reservedRegions(kind: .occlusion)
      .filter { $0.isActive }
      .map { region in
        let frame = region.frame
        return [
          "left": frame.minX, "top": frame.minY, "right": frame.maxX, "bottom": frame.maxY,
        ]
      }
  }
}
