import MediaPlayer
import SwiftUI

final class QiliuAppDelegate: NSObject, UIApplicationDelegate {
  func applicationWillTerminate(_ application: UIApplication) {
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    LivePresence.shared.endAllSynchronously()
  }
}

@main
struct Qiliu: App {
  @UIApplicationDelegateAdaptor(QiliuAppDelegate.self) private var appDelegate
  @StateObject private var playback = Playback()
  var body: some Scene {
    WindowGroup {
      Viewer().environmentObject(playback).preferredColorScheme(.dark)
    }
  }
}
