import Foundation

/// Only authoritative status observations are accepted. A missing/changed field,
/// request failure or unrecognizable response is unknown, not an offline event.
enum LiveObservation: String, Codable, Equatable {
  case live, offline, unknown

  static func huya(_ status: String) -> Self {
    switch status.uppercased() {
    case "ON": return .live
    case "OFF", "REPLAY": return .offline
    default: return .unknown
    }
  }

  static func bili(_ status: String) -> Self {
    switch status {
    case "1": return .live
    case "0", "2": return .offline
    default: return .unknown
    }
  }

  static func douyu(_ status: String, replay: String) -> Self {
    switch status {
    case "1":
      if replay == "1" { return .offline }
      return replay == "0" ? .live : .unknown
    case "0", "2": return .offline
    default: return .unknown
    }
  }

  static func douyin(_ status: String) -> Self {
    switch status {
    case "2": return .live
    case "4": return .offline
    default: return .unknown
    }
  }

  static func twitch(channel: String, stream: Any?) -> Self {
    guard !channel.isEmpty, let stream else { return .unknown }
    if stream is NSNull { return .offline }
    if let value = stream as? [String: Any], !value.isEmpty { return .live }
    return .unknown
  }

  var bool: Bool? {
    switch self {
    case .live: return true
    case .offline: return false
    case .unknown: return nil
    }
  }
}

/// Persistent state per followed room. A first observation never alerts.
/// Unknown observations do not replace the last authoritative state.
struct LiveWatchState: Codable, Equatable {
  private(set) var known: [String: LiveObservation] = [:]

  mutating func forget(_ id: String) { known.removeValue(forKey: id) }

  mutating func retainOnly(_ ids: Set<String>) {
    known = known.filter { ids.contains($0.key) }
  }

  mutating func observe(_ value: LiveObservation, for id: String) -> Bool {
    guard value != .unknown else { return false }
    let shouldNotify = known[id] == .offline && value == .live
    known[id] = value
    return shouldNotify
  }
}
