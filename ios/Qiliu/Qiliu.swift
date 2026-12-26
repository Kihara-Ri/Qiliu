import MediaPlayer
import SwiftUI
import UserNotifications

final class QiliuAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
  func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    UNUserNotificationCenter.current().delegate = self
    LiveNotificationMonitor.shared.registerBackground()
    return true
  }

  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
    willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }

  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse) async {
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
      let id = response.notification.request.content.userInfo["qiliuLiveRoom"] as? String else { return }
    await MainActor.run { LiveNotificationMonitor.shared.openRoom(id) }
  }

  func applicationWillTerminate(_ application: UIApplication) {
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    LivePresence.shared.endAllSynchronously()
  }
}

@main
struct Qiliu: App {
  @UIApplicationDelegateAdaptor(QiliuAppDelegate.self) private var appDelegate
  @StateObject private var playback = Playback()
  @StateObject private var liveAlerts = LiveNotificationMonitor.shared
  var body: some Scene {
    WindowGroup {
      Viewer().environmentObject(playback).environmentObject(liveAlerts).preferredColorScheme(.dark)
    }
  }
}
