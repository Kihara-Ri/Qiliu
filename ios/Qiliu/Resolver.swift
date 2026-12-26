import CryptoKit
import Foundation

private final class SameHostRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(
      request.url?.scheme == "https" && request.url?.host == response.url?.host ? request : nil)
  }
}

typealias Object = [String: Any]
extension Dictionary where Key == String, Value == Any {
  func obj(_ key: String) -> Object { self[key] as? Object ?? [:] }
  func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
  func str(_ key: String) -> String {
    self[key] as? String ?? (self[key] as? NSNumber)?.stringValue ?? ""
  }
}

struct Quality: Identifiable, Equatable {
  let id: String
  let label: String
  init(_ key: String, _ name: String) {
    id = key
    label = name
  }
}

struct Plan {
  var source: Source
  var lines: [URL]
  var options: [Quality] = []
  var selected = ""
  var live: Bool? = true
  var replay = false
  var lineQualityIDs: [String] = []
  var routeDiagnostics: [LineDiagnosis] = []
}

enum Resolver {
  private static let transport = URLSession(configuration: .ephemeral)
  static let agent =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"
  static func request(
    _ endpoint: String, headers: [String: String] = [:], body: Data? = nil,
    timeout: TimeInterval = 12
  )
    async throws -> (Data, HTTPURLResponse)
  {
    guard let url = URL(string: endpoint), url.scheme == "https" else { throw Issue("播放地址无效") }
    var request = URLRequest(
      url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    request.httpShouldHandleCookies = false
    request.setValue(agent, forHTTPHeaderField: "User-Agent")
    for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
    if let body {
      request.httpMethod = "POST"
      request.httpBody = body
    }
    let (data, response) = try await transport.data(
      for: request, delegate: headers["Cookie"] == nil ? nil : SameHostRedirect())
    guard let http = response as? HTTPURLResponse else { throw Issue("网络响应无效") }
    guard (200...299).contains(http.statusCode) else { throw Issue("平台返回 HTTP \(http.statusCode)") }
    return (data, http)
  }

  static func json(_ endpoint: String, headers: [String: String] = [:], body: Data? = nil)
    async throws -> Object
  {
    let (bytes, _) = try await request(endpoint, headers: headers, body: body)
    guard let value = try JSONSerialization.jsonObject(with: bytes) as? Object else {
      throw Issue("房间信息无效")
    }
    return value
  }
  static func https(_ text: String) -> URL? {
    guard let u = URL(string: text.hasPrefix("http://") ? "https://" + text.dropFirst(7) : text),
      u.scheme == "https", u.host != nil
    else { return nil }
    return u
  }

  static func resolve(_ source: Source, quality: String = "", metadata: Bool = false) async throws
    -> Plan
  {
    if !source.lines.isEmpty {
      var plan = Plan(source: source, lines: source.lines, live: nil)
      if !metadata, source.lines.count == 1, let url = source.lines.first,
        url.pathExtension.lowercased() == "m3u8",
        let master = try? await request(url.absoluteString).0, master.count < 2_000_000
      {
        if source.id.hasPrefix("https://tv.cctv.com/"),
          let text = String(data: master, encoding: .utf8) {
          let available = CCTVPlaybackPolicy.variants(text, master: url)
          let ordered = CCTVPlaybackPolicy.order(available, requested: quality)
          if let first = ordered.first {
            // Explicit published video variants instead of relying on the
            // master's automatic rendition choice. Any access failure remains
            // an error; no geographic or authorization workarounds.
            plan.options = available.map { Quality($0.id, $0.label) }
            plan.lines = ordered.map(\.url)
            plan.lineQualityIDs = ordered.map(\.id)
            plan.selected = first.id
          } else {
            plan = variants(plan, master, url, quality)
          }
        } else {
          plan = variants(plan, master, url, quality)
        }
      }
      return plan
    }
    guard let u = URL(string: source.id) else { throw Issue("房间地址无效") }
    let id = u.lastPathComponent
    let result: Plan
    switch u.host {
    case "www.huya.com": result = try await huya(source, id, quality, metadata)
    case "live.bilibili.com": result = try await bili(source, id, quality, metadata)
    case "www.douyu.com": result = try await douyu(source, id, quality, metadata)
    case "www.twitch.tv": result = try await twitch(source, id, quality, metadata)
    case "live.douyin.com", "v.douyin.com": result = try await douyin(source, quality)
    default: throw Issue("暂不支持此直播间")
    }
    if metadata { return result }
    if result.live == false { throw Issue("主播暂未开播") }
    guard !result.lines.isEmpty else { throw Issue("平台未提供可用的 HLS 线路") }
    return result
  }

  static func named(_ source: Source, _ name: String, _ site: String, _ avatar: String) -> Source {
    var saved = Source(title: name.isEmpty ? source.title : name + " · " + site, id: source.id)
    saved.avatar = https(avatar) ?? source.avatar
    return saved
  }

  static func huya(_ s: Source, _ id: String, _ q: String, _ metadata: Bool = false) async throws -> Plan {
    let response = try await json(
      "https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid=\(id)&showSecret=1",
      headers: ["Referer": s.id]
    )
    if metadata && response.str("status") != "200" { throw Issue("虎牙房间资料暂不可用") }
    let info = response.obj("data")
    let profile = info.obj("profileInfo")
    let live = info.obj("liveData")
    let hls = info.obj("stream").obj("hls")
    let saved = named(s, profile.str("nick"), "虎牙", profile.str("avatar180"))
    if metadata {
      return Plan(source: saved, lines: [], live: LiveObservation.huya(info.str("liveStatus")).bool,
        replay: info.str("liveStatus").uppercased() == "REPLAY")
    }
    var urls = [URL]()
    let opts =
      [Quality("0", "原画")]
      + hls.rows("rateArray").compactMap { row -> Quality? in
        let value = row.str("iBitRate")
        return (Int(value) ?? 0) > 0 ? Quality(value, row.str("sDisplayName")) : nil
      }
    // Use the HLS profile supplied by the platform unless the viewer explicitly chooses a rate.
    let preset =
      hls.rows("multiLine").first.flatMap {
        URLComponents(string: $0.str("url"))?.queryItems?.first(where: { $0.name == "ratio" })?
          .value
      } ?? "0"
    let selected = opts.contains(where: { $0.id == q }) ? q : preset
    for line in hls.rows("multiLine") {
      guard var url = https(line.str("url")) else { continue }
      if selected != preset,
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
      {
        var items = components.percentEncodedQueryItems?.filter { $0.name != "ratio" } ?? []
        if selected != "0" { items.append(.init(name: "ratio", value: selected)) }
        components.percentEncodedQueryItems = items
        url = components.url ?? url
      }
      if line.str("cdnType").hasPrefix("HS") { urls.insert(url, at: 0) } else { urls.append(url) }
    }
    if urls.isEmpty, let url = https(live.str("hlsUrl")) ?? https(live.str("hls")) {
      return Plan(source: saved, lines: [url], replay: true)
    }
    return Plan(
      source: saved, lines: urls, options: opts, selected: selected,
      live: urls.isEmpty ? (info.str("liveStatus") == "OFF" ? false : nil) : true)
  }

  static func bili(_ s: Source, _ id: String, _ q: String, _ metadata: Bool) async throws -> Plan {
    let headers = ["Referer": s.id, "Cookie": BiliSession.cookie() ?? ""]
    let endpoint = metadata
      ? "https://api.live.bilibili.com/room/v1/Room/get_info?room_id=\(id)"
      : "https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo?room_id=\(id)&protocol=0,1&format=0,1,2&codec=0&qn=\(Int(q) ?? 10000)&platform=web&ptype=8&dolby=5&panorama=1&mask=0&no_playurl=0"
    let response = try await json(endpoint, headers: headers)
    if metadata && response.str("code") != "0" { throw Issue("哔哩哔哩房间资料暂不可用") }
    let info = response.obj("data")
    var saved = s
    if !info.str("uid").isEmpty,
      let user = try? await json(
        "https://api.live.bilibili.com/live_user/v1/Master/info?uid=" + info.str("uid"),
        headers: headers
      ).obj("data").obj("info")
    {
      saved = named(s, user.str("uname"), "哔哩哔哩", user.str("face"))
    }
    if metadata {
      return Plan(source: saved, lines: [], live: LiveObservation.bili(info.str("live_status")).bool,
        replay: info.str("live_status") == "2")
    }
    let play = info.obj("playurl_info").obj("playurl")
    var urls = [URL]()
    var opts = [Quality]()
    var actual = ""
    for stream in play.rows("stream") where stream.str("protocol_name") == "http_hls" {
      let formats = stream.rows("format")
      for format in formats.filter({ $0.str("format_name") == "fmp4" })
        + formats.filter({ $0.str("format_name") != "fmp4" })
      {
        for codec in format.rows("codec") {
          if actual.isEmpty { actual = codec.str("current_qn") }
          guard actual == codec.str("current_qn") else { continue }
          for code in codec["accept_qn"] as? [Int] ?? []
          where !opts.contains(where: { $0.id == String(code) }) {
            let label =
              play.rows("g_qn_desc").first { $0.str("qn") == String(code) }?.str("desc")
              ?? "QN \(code)"
            opts.append(Quality(String(code), label))
          }
          for line in codec.rows("url_info") {
            if let url = https(line.str("host") + codec.str("base_url") + line.str("extra")) {
              urls.append(url)
            }
          }
        }
      }
    }
    return Plan(
      source: saved, lines: urls, options: opts, selected: actual,
      live: info["live_status"] == nil ? nil : info.str("live_status") == "1")
  }

  static func variants(_ base: Plan, _ data: Data, _ master: URL, _ q: String) -> Plan {
    var result = base
    var pending: String?
    for raw in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
      let line = String(raw)
      if line.hasPrefix("#EXT-X-STREAM-INF:") {
        pending = nil
        if let range = line.range(of: "RESOLUTION=") {
          let size = line[range.upperBound...].prefix(while: { $0.isNumber || $0 == "x" })
          if let h = size.split(separator: "x").last { pending = String(h) + "p" }
        }
      } else if !line.hasPrefix("#"), let label = pending,
        let url = URL(string: line, relativeTo: master)?.absoluteURL, url.scheme == "https"
      {
        pending = nil
        if master.host == "usher.ttvnw.net",
          ![".ttvnw.net", ".live-video.net"].contains(where: { url.host?.hasSuffix($0) == true })
        {
          continue
        }
        let key = "v\(result.options.count)"
        result.options.append(Quality(key, label))
        if key == q {
          result.lines = [url]
          result.selected = key
        }
      }
    }
    return result
  }
}

extension Resolver {
  static func douyu(_ source: Source, _ slug: String, _ q: String, _ metadata: Bool) async throws
    -> Plan
  {
    var id = slug
    if !slug.allSatisfy(\.isNumber) {
      let html = String(decoding: try await request("https://m.douyu.com/" + slug).0, as: UTF8.self)
      guard let mark = html.range(of: "<script id=\"vike_pageContext\" type=\"application/json\">"),
        let end = html[mark.upperBound...].range(of: "</script>"),
        let context = try JSONSerialization.jsonObject(
          with: Data(html[mark.upperBound..<end.lowerBound].utf8)) as? Object
      else { throw Issue("请使用斗鱼数字房间号") }
      id = context.obj("pageProps").obj("room").obj("roomInfo").obj("roomInfo").str("rid")
      guard !id.isEmpty, id.allSatisfy(\.isNumber) else { throw Issue("斗鱼别名无效") }
    }
    let room = try await json("https://www.douyu.com/betard/" + id).obj("room")
    let saved = named(source, room.str("nickname"), "斗鱼", room.str("avatar_mid"))
    let live = room.str("show_status") == "1" && room.str("videoLoop") != "1"
    if metadata {
      return Plan(source: saved, lines: [],
        live: LiveObservation.douyu(room.str("show_status"), replay: room.str("videoLoop")).bool,
        replay: room.str("show_status") == "1" && room.str("videoLoop") == "1")
    }
    if !live && room["show_status"] != nil {
      return Plan(source: saved, lines: [], live: false)
    }
    let time = String(Int64(Date().timeIntervalSince1970 * 1000))
    let auth = Insecure.MD5.hash(data: Data((id + time).utf8)).map { String(format: "%02x", $0) }
      .joined()
    let device = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    let headers = [
      "Referer": "https://m.douyu.com/", "rid": id, "time": time, "auth": auth,
      "Content-Type": "application/x-www-form-urlencoded",
    ]
    let response = try await json(
      "https://playweb.douyucdn.cn/lapi/live/hlsH5Preview/" + id, headers: headers,
      body: Data("rid=\(id)&did=\(device)&rate=0".utf8))
    let play = response.obj("data")
    guard let url = https(play.str("rtmp_url") + "/" + play.str("rtmp_live")),
      url.pathExtension == "m3u8"
    else { throw Issue("斗鱼预览暂不可用（\(response.str("error"))）") }
    let plan = Plan(source: saved, lines: [url])
    if let data = try? await request(url.absoluteString).0 { return variants(plan, data, url, q) }
    return plan
  }

  static func douyin(_ s: Source, _ q: String) async throws -> Plan {
    let (bytes, response) = try await request(
      s.id, headers: ["Referer": "https://live.douyin.com/"])
    guard let host = response.url?.host,
      host.hasSuffix(".douyin.com") || host.hasSuffix(".iesdouyin.com")
        || host == "webcast.amemv.com"
    else { throw Issue("请粘贴抖音直播间链接") }
    let html = String(decoding: bytes, as: UTF8.self)
    // The page embeds a JSON string within a push array. Decode it as data only.
    for chunk in html.components(separatedBy: "push(") where chunk.contains("roomStore") {
      guard let end = chunk.range(of: ")</script>"),
        let array = try? JSONSerialization.jsonObject(with: Data(chunk[..<end.lowerBound].utf8))
          as? [Any],
        let text = array.last as? String, let start = text.range(of: "\"roomStore\":")
      else { continue }
      var depth = 0
      var quoted = false
      var escaped = false
      let tail = text[start.upperBound...]
      for i in tail.indices {
        let c = tail[i]
        if escaped {
          escaped = false
          continue
        }
        if quoted && c == "\\" {
          escaped = true
          continue
        }
        if c == "\"" {
          quoted.toggle()
          continue
        }
        if quoted { continue }
        if c == "{" { depth += 1 }
        if c == "}" {
          depth -= 1
          if depth == 0 {
            if let store = try? JSONSerialization.jsonObject(with: Data(tail[...i].utf8))
              as? Object,
              !store.obj("roomInfo").obj("room").isEmpty
            {
              return douyinPlan(s, store.obj("roomInfo"), q)
            }
            break
          }
        }
      }
    }
    throw Issue("抖音未返回直播数据，请使用 live.douyin.com 房间链接")
  }

  static func douyinPlan(_ s: Source, _ info: Object, _ q: String) -> Plan {
    let room = info.obj("room")
    let stream = room.obj("stream_url")
    let owner = room.obj("owner").isEmpty ? info.obj("anchor") : room.obj("owner")
    let avatar = (owner.obj("avatar_thumb")["url_list"] as? [String])?.first ?? ""
    let saved = named(s, owner.str("nickname"), "抖音", avatar)
    let raw = stream.obj("live_core_sdk_data").obj("pull_data").str("stream_data")
    let core =
      (try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Object)?.obj("data") ?? [:]
    var result = Plan(source: saved, lines: [], live: LiveObservation.douyin(room.str("status")).bool)
    for (key, code, label) in [
      ("ORIGIN", "origin", "原画"), ("FULL_HD1", "uhd", "蓝光"), ("HD1", "hd", "超清"),
      ("SD1", "sd", "高清"), ("SD2", "ld", "标清"),
    ] {
      var urls = [URL]()
      for item in [stream.obj("hls_pull_url_map").str(key), core.obj(code).obj("main").str("hls")] {
        if let u = https(item), !urls.contains(u) { urls.append(u) }
      }
      if urls.isEmpty { continue }
      result.options.append(Quality(key, label))
      if result.lines.isEmpty || key == q {
        result.selected = key
        result.lines = urls
      }
    }
    if result.lines.isEmpty, let url = https(stream.str("hls_pull_url")) { result.lines = [url] }
    return result
  }

  static func twitch(_ s: Source, _ login: String, _ q: String, _ metadata: Bool) async throws
    -> Plan
  {
    let headers = [
      "Client-ID": "kimne78kx3ncx6brgo4mv6wki5h1ko", "Origin": "https://player.twitch.tv",
      "Referer": "https://player.twitch.tv/", "Content-Type": "application/json",
    ]
    func gql(_ op: String, _ hash: String, _ vars: Object) async throws -> Object {
      let data = try JSONSerialization.data(
        withJSONObject: [
          "operationName": op, "variables": vars,
          "extensions": ["persistedQuery": ["version": 1, "sha256Hash": hash]],
        ] as Object)
      return try await json("https://gql.twitch.tv/gql", headers: headers, body: data).obj("data")
    }
    let user = try await gql(
      "ChannelShell", "fea4573a7bf2644f5b3f2cbbdcbee0d17312e48d2e55f080589d053aad353f11",
      ["login": login]
    ).obj("userOrError")
    let saved = named(s, user.str("displayName"), "Twitch", user.str("profileImageURL"))
    if metadata {
      return Plan(source: saved, lines: [],
        live: LiveObservation.twitch(channel: user.str("login"), stream: user["stream"]).bool)
    }
    if user["stream"] is NSNull {
      return Plan(source: saved, lines: [], live: user.isEmpty ? nil : false)
    }
    let token = try await gql(
      "PlaybackAccessToken", "ed230aa1e33e07eebb8928504583da78a5173989fadfb1ac94be06a04f3cdbe9",
      [
        "isLive": true, "login": login, "isVod": false, "vodID": "", "playerType": "embed",
        "platform": "site",
      ]
    ).obj("streamPlaybackAccessToken")
    guard !token.str("signature").isEmpty else { throw Issue("Twitch 未提供播放权限") }
    var url = URL(
      string:
        "https://usher.ttvnw.net/api/v2/channel/hls/\(login).m3u8?platform=web&allow_source=true&allow_audio_only=true&playlist_include_framerate=true&supported_codecs=h264&p=\(Int.random(in:1...999999))"
    )!
    url.append(queryItems: [
      .init(name: "sig", value: token.str("signature")),
      .init(name: "token", value: token.str("value")),
    ])
    let data = try await request(
      url.absoluteString,
      headers: ["Referer": "https://player.twitch.tv/", "Origin": "https://player.twitch.tv"]
    ).0
    let plan = variants(Plan(source: saved, lines: [url]), data, url, q.isEmpty ? "v0" : q)
    if plan.options.isEmpty { throw Issue("Twitch 没有可播放的视频线路") }
    return plan
  }
}
