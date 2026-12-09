import Cocoa
import FlutterMacOS
import app_links
import media_kit_video // GLITCH

@main
class AppDelegate: FlutterAppDelegate {
  public override func application(_ application: NSApplication,
                                 continue userActivity: NSUserActivity,
                                 restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
    guard let url = AppLinks.shared.getUniversalLink(userActivity) else {
      return false
    }
    AppLinks.shared.handleLink(link: url.absoluteString)
    return false
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  // GLITCH
  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    VideoOutputManager.sharedGlitch?.detachWakeupsGlitch()
    return .terminateNow
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
