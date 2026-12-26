import Foundation

struct Source: Codable, Identifiable, Equatable {
  let title: String
  let id: String
  var lines: [URL] = []

  var avatar: URL?
  var country: String?
  var categories: [String]?
  var languages: [String]?

  static func parse(_ input: String) throws -> Source {
    var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.contains(" "),
      let range = value.range(
        of: #"https://[A-Za-z0-9.-]+/[^\s，。！）】]*"#, options: .regularExpression)
    {
      value = String(value[range])
    }
    if !value.contains("://") { value = "https://" + value }
    guard let url = URL(string: value), url.scheme == "https", let host = url.host,
      url.user == nil, url.password == nil
    else { throw Issue("请输入 HTTPS 地址") }
    if ["m3u8", "mp4", "m4v", "mov"].contains(url.pathExtension.lowercased()) {
      return Source(title: host + " · " + url.lastPathComponent, id: value, lines: [url])
    }
    var room = url.pathComponents.dropFirst().first ?? ""
    if ["douyu.com", "www.douyu.com", "m.douyu.com"].contains(host),
      let rid = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: {
        $0.name == "rid"
      })?.value
    {
      room = rid
    }
    guard !room.isEmpty, room.count <= 64,
      room.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
    else {
      throw Issue("请检查房间号或播放地址")
    }
    switch host.lowercased() {
    case "douyu.com", "www.douyu.com", "m.douyu.com":
      return Source(title: "斗鱼 · " + room, id: "https://www.douyu.com/" + room)
    case "live.douyin.com", "v.douyin.com":
      return Source(
        title: "抖音 · " + room,
        id: "https://" + host + "/" + room + (host == "v.douyin.com" ? "/" : ""))
    case "twitch.tv", "www.twitch.tv", "m.twitch.tv":
      guard room.count <= 25,
        room.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
      else { throw Issue("Twitch 频道名无效") }
      return Source(title: room + " · Twitch", id: "https://www.twitch.tv/" + room.lowercased())
    case "www.huya.com", "huya.com", "m.huya.com":
      return Source(title: "虎牙 · " + room, id: "https://www.huya.com/" + room)
    case "live.bilibili.com" where room.allSatisfy(\.isNumber):
      return Source(title: "哔哩哔哩 · " + room, id: "https://live.bilibili.com/" + room)
    case "tv.cctv.com", "www.cctv.com", "live.cctv.com":
      if let channel = tv.first(where: {
        url.pathComponents.prefix(3).elementsEqual(URL(string: $0.id)!.pathComponents.prefix(3))
      }) {
        return channel
      }
      fallthrough
    default: throw Issue("请输入受支持的直播间或 HTTPS 播放直链")
    }
  }

  static let tv = [("cctv1", "CCTV-1 综合"), ("cctv13", "CCTV-13 新闻")].map { slug, title in
    Source(
      title: title, id: "https://tv.cctv.com/live/\(slug)/",
      lines: [
        URL(
          string:
            "https://ldncctvwbcdtxy.liveplay.myqcloud.com/ldncctvwbcd/cdrmld\(slug)_1/index.m3u8")!
      ])
  }
}

struct Issue: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

enum Directory {
  private struct Channel: Decodable {
    let id, name, country: String
    let is_nsfw: Bool
    let closed: String?
    let categories: [String]?
  }
  private struct Feed: Decodable {
    let channel: String
    let languages: [String]?
  }
  private struct Stream: Decodable {
    let channel: String?
    let url: String
  }

  private static func fetch<T: Decodable>(_ endpoint: String) async throws -> T {
    let url = URL(string: "https://iptv-org.github.io/api/\(endpoint).json")!
    let (data, response) = try await URLSession.shared.data(from: url)
    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Issue("频道目录暂不可用") }
    return try JSONDecoder().decode(T.self, from: data)
  }

  static func load() async throws -> [Source] {
    async let channels: [Channel] = fetch("channels")
    async let streams: [Stream] = fetch("streams")
    async let feeds: [Feed]? = try? fetch("feeds")
    var languages = [String: Set<String>]()
    for feed in await feeds ?? [] {
      languages[feed.channel, default: []].formUnion(feed.languages ?? [])
    }
    var grouped = [String: [URL]]()
    for stream in try await streams {
      guard let id = stream.channel, let url = URL(string: stream.url),
        url.scheme == "https", url.pathExtension.lowercased() == "m3u8",
        !(grouped[id]?.contains(url) ?? false)
      else { continue }
      // This exact directory entry showed 花垣综合 in the Dec 25 playback check.
      if id == "CCTV1.cn", url.host == "liveplay-srs.voc.com.cn",
        url.path == "/hls/tv/134_180adf.m3u8"
      {
        continue
      }
      grouped[id, default: []].append(url)
    }
    return try await channels.compactMap { channel in
      guard !channel.is_nsfw, channel.closed == nil, let lines = grouped[channel.id] else {
        return nil
      }
      return Source(
        title: channel.name + " · " + channel.country, id: "iptv:" + channel.id, lines: lines,
        country: channel.country, categories: channel.categories,
        languages: languages[channel.id]?.sorted())
    }
  }
}

struct AnchorHit: Identifiable, Equatable {
  let source: Source
  let platform: String
  let category: String
  let live: Bool
  var id: String { source.id }
}

actor BiliBuvidCache {
  static let shared = BiliBuvidCache()
  private var buvid3: String?
  func headerCookie() async -> String {
    if let saved = BiliSession.cookie(), !saved.isEmpty { return saved }
    if let cached = buvid3 { return "buvid3=\(cached)" }
    if let data = try? await Resolver.json("https://api.bilibili.com/x/frontend/finger/spi").obj("data") {
      let b3 = data.str("b_3")
      if !b3.isEmpty {
        buvid3 = b3
        return "buvid3=\(b3)"
      }
    }
    return ""
  }
}

enum AnchorSearch {
  static func search(_ rawQuery: String) async -> [AnchorHit] {
    let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !query.isEmpty,
      let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
    else { return [] }
    async let huya = searchHuya(encoded)
    async let bili = searchBilibili(encoded)
    async let douyu = searchDouyu(encoded)
    let combined = await huya + bili + douyu
    var seen = Set<String>()
    let unique = combined.filter { seen.insert($0.id).inserted }
    return unique.sorted { a, b in
      if a.live != b.live { return a.live && !b.live }
      return false
    }
  }

  private static func searchHuya(_ encoded: String) async -> [AnchorHit] {
    let url =
      "https://search.cdn.huya.com/?m=Search&do=getSearchContent&q=\(encoded)&v=4&typ=-5&livestate=0&rows=8&start=0"
    guard let json = try? await Resolver.json(url) else { return [] }
    let docs = json.obj("response").obj("1").rows("docs")
    return docs.compactMap { doc in
      let roomId = doc.str("room_id")
      let nick = stripTags(doc.str("game_nick"))
      guard !roomId.isEmpty, roomId != "0", !nick.isEmpty else { return nil }
      let live = (doc["gameLiveOn"] as? Bool) ?? (doc.str("gameLiveOn") == "1")
      let category = stripTags(doc.str("game_name"))
      let avatar = Resolver.https(doc.str("game_avatarUrl180")) ?? Resolver.https(doc.str("game_avatarUrl52"))
      let source = Source(title: nick, id: "https://www.huya.com/\(roomId)", avatar: avatar)
      return AnchorHit(source: source, platform: "虎牙", category: category, live: live)
    }
  }

  private static func searchDouyu(_ encoded: String) async -> [AnchorHit] {
    let url =
      "https://www.douyu.com/japi/search/api/searchAnchor?kw=\(encoded)&page=1&pageSize=8&filterType=0"
    guard let json = try? await Resolver.json(url, headers: ["Referer": "https://www.douyu.com/"])
    else { return [] }
    let anchors = json.obj("data").rows("relateAnchor")
    return anchors.compactMap { row in
      let rid = row.str("rid")
      let nick = stripTags(row.str("nickName"))
      guard !rid.isEmpty, rid != "0", !nick.isEmpty else { return nil }
      let live = row.str("isLive") == "1" || (row["isLive"] as? Bool) == true
      let category = stripTags(row.str("cateName"))
      let avatar = Resolver.https(row.str("avatar"))
      let source = Source(title: nick, id: "https://www.douyu.com/\(rid)", avatar: avatar)
      return AnchorHit(source: source, platform: "斗鱼", category: category, live: live)
    }
  }

  private static func searchBilibili(_ encoded: String) async -> [AnchorHit] {
    let url =
      "https://api.bilibili.com/x/web-interface/search/type?search_type=live_user&keyword=\(encoded)&page=1"
    var headers = ["Referer": "https://search.bilibili.com/"]
    let cookie = await BiliBuvidCache.shared.headerCookie()
    if !cookie.isEmpty { headers["Cookie"] = cookie }
    guard let json = try? await Resolver.json(url, headers: headers) else { return [] }
    let rows = json.obj("data").rows("result")
    return rows.prefix(8).compactMap { row in
      let roomId = row.str("roomid")
      let nick = stripTags(row.str("uname"))
      guard !roomId.isEmpty, roomId != "0", !nick.isEmpty else { return nil }
      let live = (row["is_live"] as? Bool) == true || row.str("live_status") == "1"
      let category = stripTags(row.str("cate_name"))
      let rawFace = row.str("uface")
      let normalizedFace = rawFace.hasPrefix("//") ? "https:" + rawFace : rawFace
      let avatar = Resolver.https(normalizedFace)
      let source = Source(title: nick, id: "https://live.bilibili.com/\(roomId)", avatar: avatar)
      return AnchorHit(source: source, platform: "Bilibili", category: category, live: live)
    }
  }

  private static func stripTags(_ text: String) -> String {
    text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
