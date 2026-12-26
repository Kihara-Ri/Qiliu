import ActivityKit
import Foundation
import MediaPlayer
import UIKit

struct QiliuLiveAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    var title: String
    var platform: String
    var status: String
    var quality: String
    var isLive: Bool
    var isPaused: Bool
    var isTV: Bool
    var initial: String
    var accentIce: Bool
    var avatarData: Data?
  }

  var sourceID: String
}

@MainActor
final class LivePresence {
  static let shared = LivePresence()

  private var activity: Activity<QiliuLiveAttributes>?
  private var commandsConfigured = false
  private var artworkCacheURL: URL?
  private var artworkCache: MPMediaItemArtwork?
  private var avatarThumbCache: Data?
  private var artworkTask: Task<Void, Never>?
  private var lastState: QiliuLiveAttributes.ContentState?
  private var lastSourceID: String?

  private init() {}

  func configureRemoteCommands(onPlay: @escaping () -> Void, onPause: @escaping () -> Void, onToggle: @escaping () -> Void) {
    guard !commandsConfigured else { return }
    commandsConfigured = true
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.isEnabled = true
    center.pauseCommand.isEnabled = true
    center.togglePlayPauseCommand.isEnabled = true
    center.playCommand.addTarget { _ in
      Task { @MainActor in onPlay() }
      return .success
    }
    center.pauseCommand.addTarget { _ in
      Task { @MainActor in onPause() }
      return .success
    }
    center.togglePlayPauseCommand.addTarget { _ in
      Task { @MainActor in onToggle() }
      return .success
    }
  }

  func update(
    source: Source?,
    status: String,
    quality: String,
    isLive: Bool,
    isPaused: Bool,
    accentIce: Bool
  ) {
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-uiTest") { return }
    #endif
    guard let source else {
      clear()
      return
    }

    let title = Self.cleanTitle(source.title)
    let platform = Self.platformName(source)
    let isTV = source.id.hasPrefix("iptv:") || source.id.hasPrefix("https://tv.cctv.com/") || !source.lines.isEmpty
    let initial = String(title.prefix(1))

    updateNowPlaying(title: title, platform: platform, avatarURL: source.avatar, isPaused: isPaused)

    let cleanQuality = quality.components(separatedBy: "·").first?.trimmingCharacters(in: .whitespaces) ?? ""
    let thumbData = (source.avatar != nil && source.avatar == artworkCacheURL) ? avatarThumbCache : nil
    let state = QiliuLiveAttributes.ContentState(
      title: title,
      platform: platform,
      status: status,
      quality: cleanQuality.isEmpty ? "自动" : cleanQuality,
      isLive: isLive,
      isPaused: isPaused,
      isTV: isTV,
      initial: initial,
      accentIce: accentIce,
      avatarData: thumbData
    )

    let hasActiveActivity = (activity ?? Activity<QiliuLiveAttributes>.activities.first) != nil
    if hasActiveActivity, lastSourceID == source.id, lastState == state { return }
    lastSourceID = source.id
    lastState = state
    syncLiveActivity(sourceID: source.id, state: state)
  }

  func clear() {
    artworkTask?.cancel()
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    lastState = nil
    lastSourceID = nil
    let currentActivity = activity
    activity = nil
    Task {
      if let currentActivity {
        await currentActivity.end(nil, dismissalPolicy: .immediate)
      }
      for existing in Activity<QiliuLiveAttributes>.activities {
        await existing.end(nil, dismissalPolicy: .immediate)
      }
    }
  }

  /// Blocks briefly during `applicationWillTerminate` so SpringBoard receives the dismissal before process exit.
  nonisolated func endAllSynchronously() {
    let activities = Activity<QiliuLiveAttributes>.activities
    guard !activities.isEmpty else { return }
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached(priority: .userInitiated) {
      for item in activities {
        await item.end(nil, dismissalPolicy: .immediate)
      }
      semaphore.signal()
    }
    _ = semaphore.wait(timeout: .now() + 1.2)
  }

  private func updateNowPlaying(title: String, platform: String, avatarURL: URL?, isPaused: Bool) {
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: title,
      MPMediaItemPropertyArtist: platform,
      MPNowPlayingInfoPropertyIsLiveStream: true,
      MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0.0 : 1.0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
    ]
    if let avatarURL, avatarURL == artworkCacheURL, let artworkCache {
      info[MPMediaItemPropertyArtwork] = artworkCache
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info

    guard let avatarURL, avatarURL != artworkCacheURL else { return }
    artworkTask?.cancel()
    artworkTask = Task {
      guard let (data, _) = try? await URLSession.shared.data(from: avatarURL),
        let image = UIImage(data: data),
        !Task.isCancelled
      else { return }
      let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
      let thumb = Self.makeActivityThumbnail(from: image)
      artworkCacheURL = avatarURL
      artworkCache = artwork
      avatarThumbCache = thumb
      var updated = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
      updated[MPMediaItemPropertyArtwork] = artwork
      MPNowPlayingInfoCenter.default().nowPlayingInfo = updated
      if let thumb, var currentState = lastState, let sid = lastSourceID, currentState.avatarData != thumb {
        currentState.avatarData = thumb
        lastState = currentState
        syncLiveActivity(sourceID: sid, state: currentState)
      }
    }
  }

  /// Resize & compress anchor avatar to fit safely inside ActivityKit's 4 KB ContentState limit.
  private static func makeActivityThumbnail(from image: UIImage) -> Data? {
    for side in [48.0, 40.0, 32.0] {
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
      let resized = renderer.image { _ in
        let aspect = max(side / max(image.size.width, 1), side / max(image.size.height, 1))
        let w = image.size.width * aspect
        let h = image.size.height * aspect
        image.draw(in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
      }
      if let jpeg = resized.jpegData(compressionQuality: 0.58), jpeg.count <= 1_600 {
        return jpeg
      }
    }
    return nil
  }

  private func syncLiveActivity(sourceID: String, state: QiliuLiveAttributes.ContentState) {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
    let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
    if let existing = activity ?? Activity<QiliuLiveAttributes>.activities.first {
      activity = existing
      Task {
        await existing.update(content)
      }
    } else if UIApplication.shared.applicationState == .active {
      let attributes = QiliuLiveAttributes(sourceID: sourceID)
      do {
        activity = try Activity<QiliuLiveAttributes>.request(
          attributes: attributes,
          content: content,
          pushType: nil
        )
      } catch {
        // Retry on next foreground/state update if ActivityKit rejects transiently.
      }
    }
  }

  private static func cleanTitle(_ raw: String) -> String {
    let suffixes = [" · 哔哩哔哩", " · Bilibili", " · 虎牙", " · 斗鱼", " · 抖音", " · Twitch", " · CN"]
    var result = raw
    for suffix in suffixes where result.hasSuffix(suffix) {
      result.removeLast(suffix.count)
      break
    }
    return result.replacingOccurrences(of: " · ", with: " ").trimmingCharacters(in: .whitespaces)
  }

  private static func platformName(_ source: Source) -> String {
    if source.id.hasPrefix("https://live.bilibili.com/") { return "Bilibili" }
    if source.id.hasPrefix("https://www.huya.com/") { return "虎牙" }
    if source.id.hasPrefix("https://www.douyu.com/") { return "斗鱼" }
    if source.id.contains("douyin.com/") { return "抖音" }
    if source.id.hasPrefix("https://www.twitch.tv/") { return "Twitch" }
    if source.id.hasPrefix("https://tv.cctv.com/") { return "央视" }
    return "电视频道"
  }
}
