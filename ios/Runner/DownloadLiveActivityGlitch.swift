import ActivityKit
import UIKit

final class DownloadLiveActivityGlitch {
  static let shared = DownloadLiveActivityGlitch()
  private var pending: DownloadActivityStateGlitch?
  private var needsUpdate = false
  private var mayStart = false
  private var endingIDs: Set<String> = []
  private var worker: Task<Void, Never>?

  func update(_ state: DownloadActivityStateGlitch?, allowStart: Bool = false) {
    guard #available(iOS 16.2, *) else { return }
    pending = state
    mayStart = mayStart || allowStart
    needsUpdate = true
    guard worker == nil else { return }
    worker = Task { @MainActor in
      while self.needsUpdate {
        self.needsUpdate = false
        let allowStart = self.mayStart
        self.mayStart = false
        await self.apply(self.pending, allowStart: allowStart)
      }
      self.worker = nil
    }
  }

  @MainActor func flush() async {
    await worker?.value
  }

  @available(iOS 16.2, *)
  @MainActor private func apply(_ state: DownloadActivityStateGlitch?, allowStart: Bool) async {
    let all = Activity<DownloadActivityAttributesGlitch>.activities
    endingIDs.formIntersection(Set(all.map { $0.id }))
    let activities = all.filter {
      !endingIDs.contains($0.id) && ($0.activityState == .active || $0.activityState == .stale)
    }
    guard let state else {
      for activity in all {
        endingIDs.insert(activity.id)
        await activity.end(nil, dismissalPolicy: .immediate)
      }
      return
    }
    let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(300))
    if let activity = activities.first {
      await activity.update(content)
      for duplicate in activities.dropFirst() {
        endingIDs.insert(duplicate.id)
        await duplicate.end(nil, dismissalPolicy: .immediate)
      }
    } else if state.phase == .transferring, allowStart, UIApplication.shared.applicationState == .active,
              ActivityAuthorizationInfo().areActivitiesEnabled {
      do {
        _ = try Activity.request(attributes: DownloadActivityAttributesGlitch(identifier: UUID().uuidString),
          content: content, pushType: nil)
      } catch {
        NSLog("[GlitchDownloads] Live Activity unavailable: %@", String(describing: error))
      }
    }
  }
}
