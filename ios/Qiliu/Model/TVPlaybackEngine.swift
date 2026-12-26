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
    case .videoMissing, .displayMissing, .blackVideo, .codec, .corrupt: return true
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
