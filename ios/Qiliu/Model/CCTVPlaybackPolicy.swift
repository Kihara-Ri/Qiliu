import Foundation

/// Only quality variants explicitly advertised by CCTV's existing HTTPS
/// master on the same CDN; never fabricate a stream or bypass restrictions.
struct CCTVPlaybackVariant: Equatable {
  let id: String
  let height: Int
  let url: URL
  var label: String { "\(height)p" }
}

enum CCTVPlaybackPolicy {
  static func variants(_ playlist: String, master: URL) -> [CCTVPlaybackVariant] {
    guard master.scheme == "https", master.host == "ldncctvwbcdtxy.liveplay.myqcloud.com",
      master.path.hasPrefix("/ldncctvwbcd/"),
      playlist.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else { return [] }
    var result = [CCTVPlaybackVariant]()
    var height: Int?
    for raw in playlist.split(whereSeparator: \.isNewline) {
      let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      if line.hasPrefix("#EXT-X-STREAM-INF:") {
        height = nil
        guard let r = line.range(of: "RESOLUTION=") else { continue }
        let dimensions = line[r.upperBound...].prefix { $0.isNumber || $0 == "x" }
        let values = dimensions.split(separator: "x")
        if values.count == 2, let h = Int(values[1]), h > 0 && h <= 4320 { height = h }
      } else if !line.isEmpty && !line.hasPrefix("#"), let h = height {
        height = nil
        guard let url = URL(string: line, relativeTo: master)?.absoluteURL,
          url.scheme == "https", url.host == master.host, url.user == nil, url.password == nil,
          url.port == nil || url.port == 443, url.path.hasPrefix("/ldncctvwbcd/"),
          url.pathExtension.lowercased() == "m3u8",
          !result.contains(where: { $0.height == h })
        else { continue }
        result.append(CCTVPlaybackVariant(id: "cctv-\(h)", height: h, url: url))
      }
    }
    return result.sorted { $0.height > $1.height }
  }

  static func order(_ variants: [CCTVPlaybackVariant], requested: String) -> [CCTVPlaybackVariant] {
    guard let primary = variants.first(where: { $0.id == requested })
      // Dec 27 Japan real playback audit: CCTV-1 and CCTV-13 both had
      // corrupt 720/576/480 output, with valid sustained picture at 360p.
      // Favor that published variant for automatic startup, while retaining
      // every other quality and honoring explicit selection.
      ?? variants.first(where: { $0.height == 360 })
      ?? variants.first(where: { $0.height == 720 })
      ?? variants.filter({ $0.height <= 720 }).max(by: { $0.height < $1.height })
      ?? variants.min(by: { $0.height < $1.height }) else { return [] }
    let lower = variants.filter { $0.height < primary.height }.sorted { $0.height > $1.height }
    let higher = variants.filter { $0.height > primary.height }.sorted { $0.height < $1.height }
    return [primary] + lower + higher
  }
}

/// Audio playing is not evidence of video. Count only advancing playback
/// ticks, not stalls or a user's pause, while the first frame is absent.
struct VideoStartupEvidence {
  private(set) var observedFrame = false
  private(set) var advancingWithoutFrame = 0.0
  mutating func observe(frame: Bool, advancing: Bool, interval: Double) {
    if frame { observedFrame = true }
    if advancing && !observedFrame { advancingWithoutFrame += max(0, min(interval, 1)) }
  }
  var missingVideo: Bool { !observedFrame && advancingWithoutFrame >= 12 }
  var ready: Bool { observedFrame }
}
