import Foundation

struct Source: Codable, Identifiable, Equatable {
  let title: String
  let id: String
  var lines: [URL] = []

  var avatar: URL?
  var country: String?
  var categories: [String]?
  var languages: [String]?
  var aliases: [String]?

  private static let roomLink = try! NSRegularExpression(
    pattern:
      #"(?<![\w.@-])(?:https?://)?(?:[a-z0-9-]+\.)*(?:huya\.com|bilibili\.com|douyu\.com|douyin\.com|cctv\.com|twitch\.tv)(?:[/?#][^\s<>"'`，。；！？]*)?"#,
    options: .caseInsensitive)

  /// 整段是链接时直接用；否则从分享文案里找出支持的直播间链接（规则同桌面 source-library.ts）。
  static func parse(_ input: String) throws -> Source {
    let cleaned = input.replacingOccurrences(
      of: "[\u{200B}-\u{200D}\u{2060}\u{FEFF}]", with: "", options: .regularExpression
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    var candidates = [cleaned]
    for match in roomLink.matches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) {
      if let range = Range(match.range, in: cleaned) { candidates.append(String(cleaned[range])) }
    }
    var failure = Issue("请输入受支持的直播间或 HTTPS 播放直链")
    for candidate in candidates {
      do { return try parseLink(candidate) } catch let issue as Issue { failure = issue }
    }
    throw failure
  }

  private static func parseLink(_ input: String) throws -> Source {
    var value = input
      .replacingOccurrences(of: #"^[<(\[{（【「『《]+"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"[>)\]}）】」』》,.;!?，。；！？：、]+$"#, with: "", options: .regularExpression)
    if !value.contains("://") { value = "https://" + value }
    // 直播间链接用 http 分享时按 https 打开；媒体直链仍要求 https。
    if value.lowercased().hasPrefix("http://"), let url = URL(string: value),
      !["m3u8", "mp4", "m4v", "mov"].contains(url.pathExtension.lowercased())
    {
      value = "https://" + value.dropFirst(7)
    }
    guard let url = URL(string: value), url.scheme == "https", let host = url.host,
      url.user == nil, url.password == nil
    else { throw Issue("请输入 HTTPS 地址") }
    if ["m3u8", "mp4", "m4v", "mov"].contains(url.pathExtension.lowercased()) {
      return Source(title: host + " · " + url.lastPathComponent, id: value, lines: [url])
    }
    var room = url.pathComponents.dropFirst().first ?? ""
    // 活动页把直播间号放在 cid 参数里。
    if host.lowercased() == "bilibili.com" || (host.lowercased().hasSuffix(".bilibili.com") && !host.lowercased().hasSuffix("live.bilibili.com")),
      let cid = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "cid" })?.value,
      !cid.isEmpty, cid.allSatisfy(\.isNumber)
    {
      return Source(title: "哔哩哔哩 · " + cid, id: "https://live.bilibili.com/" + cid)
    }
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
      ],
      avatar: ChannelLogoSelection.builtin[slug == "cctv1" ? "CCTV1.cn" : "CCTV13.cn"],
      country: "CN", categories: [slug == "cctv1" ? "general" : "news"], languages: ["zho"],
      aliases: slug == "cctv1"
        ? ["CCTV-1", "中央电视台综合频道", "中央一套", "央视一套", "央视综合", "央视1", "中央1"]
        : ["CCTV-13", "中央电视台新闻频道", "中央新闻频道", "央视新闻", "央视13", "中央13"])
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
    let alt_names: [String]?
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

  /// 与桌面一致：目录线路接受公网的 http 和 https，不接受账号信息、本机和内网地址。
  static func isPublicStream(_ url: URL) -> Bool {
    guard url.scheme == "https" || url.scheme == "http", url.pathExtension.lowercased() == "m3u8",
      url.user == nil, url.password == nil, let host = url.host?.lowercased(),
      host.contains("."), !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
      !host.hasSuffix(".internal"), !host.hasSuffix(".lan")
    else { return false }
    let parts = host.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.allSatisfy({ $0.allSatisfy(\.isNumber) }) else { return true }
    let ip = parts.compactMap { UInt8($0) }
    guard parts.count == 4, ip.count == 4 else { return false }
    switch (ip[0], ip[1]) {
    case (0, _), (10, _), (127, _), (224..., _), (100, 64...127), (169, 254), (172, 16...31),
      (192, 168), (192, 0), (198, 18...19): return false
    default: return true
    }
  }

  /// 加密线路排在前面，其余保持目录顺序。
  static func ordered(_ lines: [URL]) -> [URL] {
    lines.filter { $0.scheme == "https" } + lines.filter { $0.scheme != "https" }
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
        isPublicStream(url),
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
        title: channel.name + " · " + channel.country, id: "iptv:" + channel.id, lines: ordered(lines),
        country: channel.country, categories: channel.categories,
        languages: languages[channel.id]?.sorted(), aliases: channel.alt_names)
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
  func invalidate() { buvid3 = nil }
  func headerCookie() async -> String {
    // Public search does not need the user's login cookie. A stale logged-in
    // session must not disable the Bilibili provider.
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

struct AnchorSearchResult {
  var hits: [AnchorHit] = []
  var unavailablePlatforms: [String] = []
}

enum AnchorSearch {
  static func search(_ rawQuery: String) async -> AnchorSearchResult {
    let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    // URL query values must encode &, = and #, not allow them to become parameters.
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    guard !query.isEmpty, let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed)
    else { return AnchorSearchResult() }
    async let huya = searchHuya(encoded)
    async let bili = searchBilibili(encoded)
    async let douyu = searchDouyu(encoded)
    let providers = await [("Bilibili", bili), ("虎牙", huya), ("斗鱼", douyu)]
    let all = providers.flatMap { $0.1 ?? [] }
    return AnchorSearchResult(
      hits: AnchorSearchRanking.rank(all, query: query, id: { $0.id },
        name: { $0.source.displayTitle }, platform: { $0.platform }, live: { $0.live }),
      unavailablePlatforms: providers.compactMap { $0.1 == nil ? $0.0 : nil })
  }

  private static func searchHuya(_ encoded: String) async -> [AnchorHit]? {
    let url =
      "https://search.cdn.huya.com/?m=Search&do=getSearchContent&q=\(encoded)&v=4&typ=-5&livestate=0&rows=8&start=0"
    guard let json = try? await Resolver.json(url),
      json.obj("responseHeader").str("status") == "0"
    else { return nil }
    let group = json.obj("response").obj("1")
    guard !group.isEmpty else { return nil }
    let docs = group.rows("docs")
    return docs.compactMap { doc in
      let roomId = doc.str("room_id")
      let nick = stripTags(doc.str("game_nick"))
      guard !roomId.isEmpty, roomId != "0", !nick.isEmpty else { return nil }
      let live = doc.str("gameLiveOn") == "1"
      let category = stripTags(doc.str("game_name"))
      let avatar = Resolver.https(doc.str("game_avatarUrl180")) ?? Resolver.https(doc.str("game_avatarUrl52"))
      let source = Source(title: nick, id: "https://www.huya.com/\(roomId)", avatar: avatar)
      return AnchorHit(source: source, platform: "虎牙", category: category, live: live)
    }
  }

  private static func searchDouyu(_ encoded: String) async -> [AnchorHit]? {
    let url =
      "https://www.douyu.com/japi/search/api/searchAnchor?kw=\(encoded)&page=1&pageSize=8&filterType=0"
    guard let json = try? await Resolver.json(url, headers: ["Referer": "https://www.douyu.com/"]),
      json.str("error") == "0", !json.obj("data").isEmpty
    else { return nil }
    let anchors = json.obj("data").rows("relateAnchor")
    return anchors.compactMap { row in
      let rid = row.str("rid")
      let nick = stripTags(row.str("nickName"))
      guard !rid.isEmpty, rid != "0", !nick.isEmpty else { return nil }
      let live = row.str("isLive") == "1"
      let category = stripTags(row.str("cateName"))
      let avatar = Resolver.https(row.str("avatar"))
      let source = Source(title: nick, id: "https://www.douyu.com/\(rid)", avatar: avatar)
      return AnchorHit(source: source, platform: "斗鱼", category: category, live: live)
    }
  }

  private static func searchBilibili(_ encoded: String) async -> [AnchorHit]? {
    let url =
      "https://api.bilibili.com/x/web-interface/search/type?search_type=live_user&keyword=\(encoded)&page=1"
    func get() async -> Object? {
      let cookie = await BiliBuvidCache.shared.headerCookie()
      var headers = ["Referer": "https://search.bilibili.com/"]
      if !cookie.isEmpty { headers["Cookie"] = cookie }
      guard let json = try? await Resolver.json(url, headers: headers),
        json.str("code") == "0", !json.obj("data").isEmpty else { return nil }
      return json.obj("data")
    }
    var result = await get()
    if result == nil && !Task.isCancelled {
      // Retry once with newly obtained anonymous session metadata.
      await BiliBuvidCache.shared.invalidate()
      result = await get()
    }
    guard let result else { return nil }
    guard let rows = result["result"] as? [Object] else {
      return result.str("numResults") == "0" ? [] : nil
    }
    return rows.prefix(8).compactMap { row in
      let roomId = row.str("roomid")
      let nick = stripTags(row.str("uname"))
      guard !roomId.isEmpty, roomId != "0", !nick.isEmpty else { return nil }
      let live = row.str("is_live") == "1" || row.str("live_status") == "1"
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
