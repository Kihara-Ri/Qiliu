import Foundation

/// 界面与实况活动共用的显示规则，避免各处各写一份。
extension Source {
  /// 去掉平台后缀与「·」分隔后的标题，例如「哔哩哔哩 · 123」→「哔哩哔哩 123」。
  var displayTitle: String {
    let suffixes = [" · 哔哩哔哩", " · Bilibili", " · 虎牙", " · 斗鱼", " · 抖音", " · Twitch", " · CN"]
    var result = title
    for suffix in suffixes where result.hasSuffix(suffix) {
      result.removeLast(suffix.count)
      break
    }
    return result.replacingOccurrences(of: " · ", with: " ").trimmingCharacters(in: .whitespaces)
  }

  var platformName: String {
    if id.hasPrefix("customTV:") { return "自定义频道" }
    if id.hasPrefix("https://live.bilibili.com/") { return "Bilibili" }
    if id.hasPrefix("https://www.huya.com/") { return "虎牙" }
    if id.hasPrefix("https://www.douyu.com/") { return "斗鱼" }
    if id.contains("douyin.com/") { return "抖音" }
    if id.hasPrefix("https://www.twitch.tv/") { return "Twitch" }
    if id.hasPrefix("https://tv.cctv.com/") { return "央视" }
    return "电视频道"
  }

  /// 电视频道与媒体直链：自带线路，不查询开播状态。
  var isTelevision: Bool {
    id.hasPrefix("iptv:") || id.hasPrefix("https://tv.cctv.com/") || !lines.isEmpty
  }
}

extension Quality {
  /// 平台画质名中「·」之前的部分，例如「原画 · 10000」→「原画」。
  var displayLabel: String { Quality.displayLabel(label) }

  static func displayLabel(_ raw: String) -> String {
    let base = raw.components(separatedBy: "·").first?.trimmingCharacters(in: .whitespaces) ?? raw
    return base.isEmpty ? "自动" : base
  }
}
