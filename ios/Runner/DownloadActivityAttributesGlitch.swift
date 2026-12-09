import ActivityKit

@available(iOS 16.2, *)
struct DownloadActivityAttributesGlitch: ActivityAttributes {
  typealias ContentState = DownloadActivityStateGlitch
  var identifier: String
}
