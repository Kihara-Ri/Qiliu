import Foundation

/// 电视频道当前不能播放的原因：短标签放在列表里，说明放在播放区。
struct TVUnavailability: Codable, Equatable {
  let label: String
  let detail: String
  /// 源站本身的限制，重试没有意义，也不会过期。
  var permanent = false
}

/// 记录哪些电视频道放不了。央视官方线路是固定结论，其余来自本机的播放结果
/// 或清单检查，过期或换线路后作废，重新播放成功立即清除。
enum TVAvailability {
  static let lifetime: TimeInterval = 6 * 3600
  private static let key = "tvDirectory.unavailable.v1"

  struct Record: Codable, Equatable {
    let reason: TVUnavailability
    let lines: [URL]
    let date: Date
    /// 只读过清单得出的结论；清单恢复后可以自动清除。
    let fromProbe: Bool
  }

  /// 央视官方线路的画面经过加扰（流名带 cdrm），系统播放器只能放出声音。
  static let scrambled = TVUnavailability(
    label: "官方加密", detail: "央视对这路直播的画面做了加密，应用内只有声音、没有画面。请在央视网或央视频观看。",
    permanent: true)

  static func blocked(_ source: Source) -> TVUnavailability? {
    guard !source.lines.isEmpty, source.lines.allSatisfy({
      $0.path.contains("/ldncctvwbcd/cdrm")
    }) else { return nil }
    return scrambled
  }

  static func current(_ source: Source, in records: [String: Record], now: Date = Date()) -> TVUnavailability? {
    if let fixed = blocked(source) { return fixed }
    guard let record = records[TVDirectoryCatalog.identity(source)], record.lines == source.lines,
      isFresh(record, now: now) else { return nil }
    return record.reason
  }

  private static func isFresh(_ record: Record, now: Date) -> Bool {
    let age = now.timeIntervalSince(record.date)
    return age >= 0 && age < lifetime
  }

  /// 播放失败的结论。本机断网、播放中途停住都不能说明频道坏了，返回 nil。
  static func reason(for result: PlaybackDiagnosis) -> TVUnavailability? {
    let label: String
    switch result {
    case .http(let status):
      switch status {
      case 401, 403: label = "源站拒绝访问"
      case 404, 410: label = "线路已失效"
      case 451: label = "地区或法律限制"
      case 429: return nil
      case 500...599: label = "源站故障"
      default: label = "HTTP \(status)"
      }
    case .geographicRestriction: label = "地区限制"
    case .network(let evidence):
      if ["-1009", "-1005", "-1020"].contains(where: { evidence.contains($0) }) { return nil }
      label = "连接失败"
    case .manifest, .notHLS: label = "线路内容无效"
    case .codec: label = "格式不支持"
    case .protected: label = "内容受保护"
    case .videoMissing: label = "只有声音"
    case .corrupt: label = "画面异常"
    case .timeout: label = "连接超时"
    case .ended: label = "直播已结束"
    case .unavailable, .unknown: label = "无法播放"
    case .connecting, .videoDecoded, .clockAdvanced, .manifestReachable, .stalled: return nil
    }
    return TVUnavailability(label: label, detail: result.detail)
  }

  /// 只看清单时，仅采信源站明确给出的失效；403 可能只针对清单检查，留给实际播放判断。
  static func probeReason(_ results: [PlaybackDiagnosis]) -> TVUnavailability? {
    guard !results.isEmpty, results.allSatisfy({
      switch $0 {
      case .geographicRestriction, .http(404), .http(410), .http(451), .http(500...599): return true
      default: return false
      }
    }) else { return nil }
    return reason(for: results[0])
  }

  static func read(store: UserDefaults, now: Date = Date()) -> [String: Record] {
    guard let data = store.data(forKey: key),
      let records = try? JSONDecoder().decode([String: Record].self, from: data) else { return [:] }
    return records.filter { isFresh($0.value, now: now) }
  }

  static func save(_ records: [String: Record], store: UserDefaults) {
    store.set(try? JSONEncoder().encode(records.filter { isFresh($0.value, now: Date()) }), forKey: key)
  }
}
