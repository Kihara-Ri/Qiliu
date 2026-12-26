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
    if neutral * 100 >= (rgba.count / 4) * 97 && hi - lo <= 14 { return .neutralGray }
    // CCTV-13 failed output showed a detailed/noisy top strip over
    // nearly featureless, desaturated vertical blocks across the rest.
    // The caller supplies a 16x16 downsample. Demand broad coverage and
    // repeated vertical runs (not merely the overall average color).
    guard rgba.count == 16*16*4 else { return .normal }
    var lowChroma = 0, flatColumns = 0, pairs = 0, flatPairs = 0
    var bodyLow = 255, bodyHigh = 0
    for x in 0..<16 {
      var columnMin = 255, columnMax = 0, previous: Int?
      for y in 4..<16 {
        let i = (y*16+x)*4
        let r = Int(rgba[i]), g = Int(rgba[i+1]), b = Int(rgba[i+2])
        let level = (r+g+b)/3
        if max(r,g,b)-min(r,g,b) <= 30 && (70...205).contains(level) { lowChroma += 1 }
        columnMin = min(columnMin, level); columnMax = max(columnMax, level)
        if let previous { pairs += 1; if abs(level-previous) <= 5 { flatPairs += 1 } }
        previous = level
      }
      if columnMax-columnMin <= 12 { flatColumns += 1 }
      bodyLow = min(bodyLow,columnMin); bodyHigh = max(bodyHigh,columnMax)
    }
    if lowChroma >= 184 && flatColumns >= 14 && flatPairs * 100 >= pairs * 94 && bodyHigh-bodyLow <= 80 {
      return .neutralGray
    }
    return .normal
  }
}
struct TVGrayFrameEvidence {
  private(set) var grayCount = 0
  private(set) var firstGray: Double?
  private(set) var persistentGray = false
  private(set) var normalObserved = false
  private(set) var consecutiveNormal = 0
  var stableNormal: Bool { consecutiveNormal >= 2 }
  mutating func observe(_ tone: TVFrameTone, at seconds: Double) {
    if tone == .normal {
      normalObserved = true
      consecutiveNormal += 1
      grayCount = 0
      firstGray = nil
      persistentGray = false
    } else {
      consecutiveNormal = 0
      if firstGray == nil { firstGray = seconds }
      grayCount += 1
      persistentGray = grayCount >= 3 && seconds - (firstGray ?? seconds) >= 3.0
    }
  }
}
