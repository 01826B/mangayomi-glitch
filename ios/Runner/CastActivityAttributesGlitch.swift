import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct CastActivityAttributesGlitch: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var title: String
    var route: String
    var started: Date
  }

  var identifier: String
}
