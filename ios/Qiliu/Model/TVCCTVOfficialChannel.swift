import Foundation

/// Broadcaster's original player in an in-app browser. It retains the site's
/// own ads, playback controls, sign-in, geographical and programme restrictions.
enum TVCCTVOfficialChannel: String, Identifiable, CaseIterable {
  case cctv1, cctv4, cctv13

  var id: String { rawValue }
  var title: String {
    switch self {
    case .cctv1: return "CCTV-1 综合"
    case .cctv4: return "CCTV-4 中文国际（亚洲）"
    case .cctv13: return "CCTV-13 新闻"
    }
  }
  var url: URL { URL(string: "https://tv.cctv.com/live/\(rawValue)/m/index.shtml")! }

  /// Exact catalog identity only: never send a similarly named arbitrary
  /// custom address or community channel to a different station.
  static func forSource(_ source: Source) -> Self? {
    switch ChannelLogoSelection.catalogID(source.id)?.lowercased() {
    case "cctv1.cn": return .cctv1
    case "cctv13.cn": return .cctv13
    case "cctv4asia.cn": return .cctv4
    default: return nil
    }
  }

  static func matchesInternational(_ query: String) -> Bool {
    let q = TVDirectoryCatalog.normalize(query)
    guard !q.isEmpty else { return false }
    return ["CCTV4", "央视四套", "央视4", "中央四套", "中央4", "中文国际", "CCTV4亚洲", "央视国际", "中国新闻"].map(TVDirectoryCatalog.normalize)
      .contains { $0 == q || (q.count >= 3 && $0.contains(q)) }
  }

  static func allowsNavigation(_ url: URL) -> Bool {
    guard url.scheme == "https", let host = url.host?.lowercased(),
      url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return false }
    return host == "cctv.com" || host.hasSuffix(".cctv.com")
      || host == "cctv.cn" || host.hasSuffix(".cctv.cn")
  }
}
