import Foundation

enum TVPlaybackEngine: String {
  case native, compatibility
  var label: String { self == .native ? "AVPlayer" : "VLC 兼容内核" }
}

/// Decoder fallback only. Network denial and protection are not decoding
/// errors; never manipulate credentials, headers, keys or geographic access.
enum TVEngineFallbackPolicy {
  static func canRetry(_ result: PlaybackDiagnosis) -> Bool {
    switch result {
    case .videoMissing, .displayMissing, .blackVideo, .grayVideo, .codec, .corrupt: return true
    default: return false
    }
  }

  static func manifestAllowsCompatibility(_ result: PlaybackDiagnosis) -> Bool {
    guard case .manifestReachable(let evidence) = result else { return false }
    // A key declaration or truncated metadata is not evidence of clear media.
    return !evidence.contains("加密") && !evidence.contains("保护机制") && !evidence.contains("仅检查前部")
  }
}

struct TVCompatibilityEvidence {
  var advancingWithoutPicture = 0.0
  var observedPicture = false

  mutating func observe(decoded: Int, displayed: Int, hasOutput: Bool, advancing: Bool, interval: Double) {
    if decoded > 0 && displayed > 0 && hasOutput { observedPicture = true }
    if advancing && !observedPicture { advancingWithoutPicture += max(0, min(interval, 1)) }
  }
  var missingPicture: Bool { !observedPicture && advancingWithoutPicture >= 12 }
}

// Sampled luminance and chroma only; a single gray scene is not failed video.
enum TVFrameTone: Equatable {
  case neutralGray, normal
  static func classify(rgba: [UInt8]) -> Self? {
    guard rgba.count >= 16, rgba.count % 4 == 0 else { return nil }
    var neutral = 0
    var lo = 255, hi = 0
    for i in stride(from: 0, to: rgba.count, by: 4) {
      let r = Int(rgba[i]), g = Int(rgba[i+1]), b = Int(rgba[i+2])
      let y = (r + g + b) / 3
      if abs(r-g) <= 5 && abs(g-b) <= 5 && (105...150).contains(y) { neutral += 1 }
      lo = min(lo, y); hi = max(hi, y)
    }
    return neutral * 100 >= (rgba.count / 4) * 97 && hi - lo <= 14 ? .neutralGray : .normal
  }
}
struct TVGrayFrameEvidence {
  private(set) var grayCount = 0
  private(set) var firstGray: Double?
  private(set) var persistentGray = false
  private(set) var normalObserved = false
  mutating func observe(_ tone: TVFrameTone, at seconds: Double) {
    if tone == .normal {
      normalObserved = true
      grayCount = 0
      firstGray = nil
      persistentGray = false
    } else {
      if firstGray == nil { firstGray = seconds }
      grayCount += 1
      persistentGray = grayCount >= 3 && seconds - (firstGray ?? seconds) >= 3.0
    }
  }
}
