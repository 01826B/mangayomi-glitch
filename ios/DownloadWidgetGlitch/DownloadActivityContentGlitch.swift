import SwiftUI

struct DownloadActivityContentGlitch: View {
  let state: DownloadActivityStateGlitch
  let stale: Bool
  var island = false

  private var tint: Color { DownloadActivityPresentationGlitch.tint(state) }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !island {
        HStack(alignment: .top, spacing: 12) {
          DownloadActivityBadgeGlitch(state: state)
          DownloadActivityTitlesGlitch(state: state)
          Spacer(minLength: 8)
          DownloadActivityCountGlitch(state: state)
        }
      }
      DownloadActivityBarGlitch(fraction: state.fraction, tint: tint)
      HStack(spacing: 8) {
        Spacer(minLength: 0)
        Text(DownloadActivityPresentationGlitch.status(state, stale: stale))
          .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
        if state.chaptersTotal == nil && state.chapters > 1 {
          DownloadActivityChipGlitch(text: DownloadActivityPresentationGlitch.queue(state), tint: tint)
        }
        Spacer(minLength: 0)
      }
      .multilineTextAlignment(.center)
    }
    .padding(.horizontal, island ? 16 : 20)
    .padding(.top, island ? 4 : 12)
    .padding(.bottom, island ? 12 : 14)
    .dynamicTypeSize(...DynamicTypeSize.large)
  }
}

struct DownloadActivityTitlesGlitch: View {
  let state: DownloadActivityStateGlitch
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(state.title.isEmpty ? DownloadActivityStateGlitch.appName : state.title)
        .font(.headline).lineLimit(2).minimumScaleFactor(0.85)
      if let subtitle = state.subtitle, !subtitle.isEmpty {
        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
          .lineLimit(1).minimumScaleFactor(0.75)
      }
    }
    .multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct DownloadActivityBadgeGlitch: View {
  let state: DownloadActivityStateGlitch
  var body: some View {
    let tint = DownloadActivityPresentationGlitch.tint(state)
    Image(systemName: DownloadActivityPresentationGlitch.symbol(state))
      .font(.system(size: 18, weight: .semibold))
      .foregroundStyle(tint)
      .frame(width: 36, height: 36)
      .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }
}

struct DownloadActivityCountGlitch: View {
  let state: DownloadActivityStateGlitch
  var body: some View {
    VStack(alignment: .trailing, spacing: 0) {
      Text("\(state.percent)%")
        .font(.title3.weight(.semibold)).monospacedDigit()
        .contentTransition(.numericText())
      Text(state.countText)
        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        .contentTransition(.numericText())
    }
    .lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1)
  }
}

struct DownloadActivityBarGlitch: View {
  let fraction: Double
  let tint: Color
  var body: some View {
    GeometryReader { geometry in
      ZStack(alignment: .leading) {
        Capsule().fill(tint.opacity(0.18))
        Capsule().fill(tint)
          .frame(width: max(6, geometry.size.width * min(1, max(0, fraction))))
      }
    }
    .frame(height: 6)
  }
}

struct DownloadActivityRingGlitch: View {
  let state: DownloadActivityStateGlitch
  var size: CGFloat = 16
  var body: some View {
    let tint = DownloadActivityPresentationGlitch.tint(state)
    ZStack {
      Circle().stroke(tint.opacity(0.25), lineWidth: size / 6)
      Circle().trim(from: 0, to: max(0.02, state.fraction))
        .stroke(tint, style: StrokeStyle(lineWidth: size / 6, lineCap: .round))
        .rotationEffect(.degrees(-90))
    }
    .frame(width: size, height: size)
  }
}

struct DownloadActivityChipGlitch: View {
  let text: String
  let tint: Color
  var body: some View {
    Text(text).font(.caption2.weight(.medium)).monospacedDigit().lineLimit(1)
      .padding(.horizontal, 7).padding(.vertical, 2)
      .background(tint.opacity(0.16), in: Capsule())
      .foregroundStyle(tint)
  }
}

enum DownloadActivityPresentationGlitch {
  private static var ko: Bool { Locale.preferredLanguages.first?.hasPrefix("ko") == true }

  static func tint(_ state: DownloadActivityStateGlitch) -> Color {
    switch state.phase {
    case .transferring: return Color(red: 0.33, green: 0.56, blue: 1.0)
    case .ready: return Color(red: 0.25, green: 0.78, blue: 0.47)
    case .failed: return Color(red: 1.0, green: 0.52, blue: 0.3)
    }
  }

  static func symbol(_ state: DownloadActivityStateGlitch) -> String {
    switch state.phase {
    case .transferring: return (state.preparing ?? 0) > 0 && state.total == 0 ? "list.bullet.clipboard" : "arrow.down"
    case .ready: return "checkmark"
    case .failed: return "exclamationmark"
    }
  }

  static func queue(_ state: DownloadActivityStateGlitch) -> String {
    let others = max(0, state.chapters - 1)
    return ko ? "외 \(others)개 회차" : "+\(others) more"
  }

  static func status(_ state: DownloadActivityStateGlitch, stale: Bool) -> String {
    switch state.phase {
    case .ready: return ko ? "전송 완료 · 앱을 열어 마무리" : "Transferred · Open the app to finish"
    case .failed: return ko ? "전송 실패 · 앱에서 확인" : "Transfer failed · Check the app"
    case .transferring:
      if let preparing = state.preparing, preparing > 0 {
        if state.requiresForeground == true { return ko ? "준비 대기 · 앱을 열어 계속" : "Preparation paused · Open the app" }
        return ko ? "\(preparing)개 회차 준비 중" : "Preparing \(preparing) chapter(s)"
      }
      if stale { return ko ? "마지막 확인된 진행률 · 앱에서 확인" : "Last known progress · Check the app" }
      if let failures = state.failures, failures > 0 { return ko ? "전송 중 · \(failures)개 파일 실패" : "Transferring · \(failures) file(s) failed" }
      if let waiting = state.waiting, waiting > 0 { return ko ? "연결·재시도 대기 \(waiting)개" : "Waiting for connection · \(waiting) file(s)" }
      return ko ? "전송 중" : "Transferring"
    }
  }
}
