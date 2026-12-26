import Foundation

/// Public broadcaster-owned manifests, checked as text only. A readable
/// manifest is neither proof of ongoing playback nor permission to re-publish media.
/// Never substitute an unverified mirror for these channels.
enum TVPublicSources {
  static let channels: [Source] = [
    Source(title: "NHK WORLD-JAPAN", id: "iptv:NHKWorldJapan.jp", lines: [
      URL(string: "https://master.nhkworld.jp/nhkworld-tv/playlist/live.m3u8")!,
      URL(string: "https://media-tyo.hls.nhkworld.jp/hls/w/live/master.m3u8")!,
      URL(string: "https://media-osa.hls.nhkworld.jp/hls/w/live/master.m3u8")!
    ], country: "JP", categories: ["news"], languages: ["eng"], aliases: ["NHK 国际", "NHK国际台", "NHKワールド"]),
    Source(title: "Shop Channel", id: "iptv:ShopChannel.jp", lines: [
      URL(string: "https://stream3.shopch.jp/HLS/master.m3u8")!
    ], country: "JP", categories: ["shop"], languages: ["jpn"], aliases: ["ショップチャンネル"]),
    Source(title: "CGTN 英语新闻", id: "iptv:CGTN.cn", lines: [
      URL(string: "https://news.cgtn.com/resource/live/english/cgtn-news.m3u8")!,
      URL(string: "https://english-livebkali.cgtn.com/live/encgtn_0.m3u8")!
    ], country: "CN", categories: ["news"], languages: ["eng"], aliases: ["CGTN", "中国环球电视网", "英语新闻"])
  ]

  static func preferred(_ source: Source) -> Source {
    // Old catalog bookmarks may store a stale mirror instead of the
    // corresponding broadcaster route. Use the exact channel identity,
    // not a title match; manual custom entries remain untouched.
    if let channelID = ChannelLogoSelection.catalogID(source.id)?.lowercased(),
      let canonical = Source.tv.first(where: { ChannelLogoSelection.catalogID($0.id)?.lowercased() == channelID }) {
      return canonical
    }
    guard let official = channels.first(where: { $0.id == source.id }) else { return source }
    var enriched = official
    enriched.avatar = source.avatar ?? official.avatar
    return enriched
  }
}

/// Only platform-supported embedded playback. An unavailable platform
/// is never disguised as a native URL or a channel that can play.
struct TVAuthorizedNews: Identifiable, Equatable {
  let id: String
  let title: String
  let author: String
  let channelID: String
  let videoID: String
  let aliases: [String]

  // Official ANNnewsCH broadcast; the public oEmbed response confirmed the
  // broadcaster/title on 2026-12-26. The provider may end or replace the video.
  static let japan: [Self] = [
    .init(id: "ann-news24", title: "テレ朝NEWS24", author: "ANNnewsCH",
      channelID: "UCGCZAYq5Xxojl_tSXcVJhiQ", videoID: "coYw-eVU0Ks",
      aliases: ["ANN News", "朝日新闻", "电视朝日新闻", "テレ朝", "朝日", "テレビ朝日"])
  ]

  static func search(_ input: String) -> [Self] {
    let query = TVDirectoryCatalog.normalize(input)
    guard !query.isEmpty else { return [] }
    return japan.filter { entry in
      ([entry.title, entry.author] + entry.aliases).map(TVDirectoryCatalog.normalize)
        .contains { $0.contains(query) }
    }
  }

  var embedURL: URL {
    URL(string: "https://www.youtube.com/embed/\(videoID)?playsinline=1")!
  }

  var channelURL: URL { URL(string: "https://www.youtube.com/channel/\(channelID)")! }
  static func referrer(bundleID: String) -> String { "https://" + bundleID.lowercased() }
}
