import Foundation

/// Official web/app entrypoints; never passed to the native player as media URLs.
struct OfficialTVEntry: Identifiable, Equatable {
  let id: String
  let title: String
  let subtitle: String
  let url: URL
  let country: String
  let aliases: [String]
  let excludedCatalogIDs: [String]

  static let japan: [Self] = [
    .init(id: "official.tv-tokyo", title: "テレビ東京", subtitle: "官方实时配信说明与节目表",
      url: URL(string: "https://www.tv-tokyo.co.jp/tx-realtime/")!, country: "JP",
      aliases: ["东京台", "东京电视台", "東京テレビ", "東京電視台", "テレ東", "TV Tokyo", "Television Tokyo", "テレビ東京"],
      excludedCatalogIDs: ["TVTokyo.jp"]),
    .init(id: "official.tver", title: "TVer 民放五大台", subtitle: "日本テレビ、テレビ朝日、TBS、テレビ東京、フジテレビ",
      url: URL(string: "https://tver.jp/live")!, country: "JP",
      aliases: ["TVer", "日本电视台", "日本テレビ", "日テレ", "电视朝日", "テレビ朝日", "テレ朝", "TBS", "富士电视台", "フジテレビ", "民放", "日本电视"],
      excludedCatalogIDs: []),
    .init(id: "official.tokyo-mx", title: "TOKYO MX", subtitle: "官方配信列表，部分新闻与节目",
      url: URL(string: "https://s.mxtv.jp/stream/")!, country: "JP",
      aliases: ["东京MX", "東京MX", "东京MX电视台", "東京メトロポリタンテレビジョン"],
      excludedCatalogIDs: ["TokyoMX.jp", "TokyoMX1.jp", "TokyoMX2.jp"]),
    .init(id: "official.weathernews", title: "ウェザーニュース LiVE", subtitle: "官方 24 小时天气与防灾直播",
      url: URL(string: "https://weathernews.jp/wnl/")!, country: "JP",
      aliases: ["Weathernews", "日本天气", "天气新闻", "ウェザーニュース"],
      excludedCatalogIDs: ["Weathernews.jp"]),
    .init(id: "official.nhkworld", title: "NHK WORLD-JAPAN", subtitle: "国际版英语节目，官方免费 App；并非国内 NHK 総合",
      url: URL(string: "https://apps.apple.com/jp/app/nhk-world-japan/id350732480")!, country: "JP",
      aliases: ["NHK World", "NHK 国际", "NHK国际台", "NHKワールド"],
      excludedCatalogIDs: ["NHKWorldJapan.jp"])
  ]

  static func search(_ query: String) -> [Self] {
    let q = TVDirectoryCatalog.normalize(query)
    guard !q.isEmpty else { return [] }
    return japan.compactMap { item -> (Self, Int)? in
      let names = ([item.title] + item.aliases).map(TVDirectoryCatalog.normalize)
      if names.contains(q) { return (item, 0) }
      if names.contains(where: { $0.hasPrefix(q) }) { return (item, 1) }
      if names.contains(where: { $0.contains(q) }) { return (item, 2) }
      return nil
    }.sorted { $0.1 < $1.1 }.map { $0.0 }
  }
}
