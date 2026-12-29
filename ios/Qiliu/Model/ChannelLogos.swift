import Foundation

struct ChannelLogoRecord: Decodable {
  let channel: String?
  let feed: String?
  let url: String
  let format: String?
  let in_use: Bool?
}

enum ChannelLogoSelection {
  /// The directory lists many alternative and feed-specific marks. Choose a
  /// current raster logo; a channel-wide mark always wins over a feed affiliate.
  static func select(_ records: [ChannelLogoRecord]) -> [String: URL] {
    var chosen = [String: (URL, Bool)]()
    for record in records {
      guard record.in_use == true, let channel = record.channel, !channel.isEmpty,
        let url = safeURL(record.url) else { continue }
      let format = record.format?.lowercased() ?? url.pathExtension.lowercased()
      guard ["png", "jpg", "jpeg", "webp", "gif", "avif"].contains(format) else { continue }
      let isFeed = record.feed != nil
      if let current = chosen[channel], !current.1 || isFeed { continue }
      chosen[channel] = (url, isFeed)
    }
    return chosen.mapValues { $0.0 }
  }

  static func safeURL(_ value: String) -> URL? {
    guard let url = URL(string: value), url.scheme == "https",
      let host = url.host?.lowercased(), host.contains("."),
      !host.hasSuffix(".local"), !host.hasSuffix(".localhost"),
      !host.hasSuffix(".internal"), !host.hasSuffix(".lan"),
      !host.contains(":"), host.range(of: "[a-z]", options: .regularExpression) != nil,
      url.user == nil, url.password == nil, url.port == nil || url.port == 443
    else { return nil }
    return url
  }

  // Verified current channel-wide marks from iptv-org/api/logos.json.
  static let builtin: [String: URL] = [
    "CCTV1.cn": URL(string: "https://i.imgur.com/TpA3cUl.png")!,
    "CCTV13.cn": URL(string: "https://i.imgur.com/6MTar6J.png")!
  ]

  static func catalogID(_ sourceID: String) -> String? {
    if sourceID.hasPrefix("iptv:") { return String(sourceID.dropFirst(5)) }
    if sourceID == "https://tv.cctv.com/live/cctv1/" { return "CCTV1.cn" }
    if sourceID == "https://tv.cctv.com/live/cctv13/" { return "CCTV13.cn" }
    return nil
  }
}

/// Share one index download for the directory and previously saved favorites.
/// Cache the selected URL index for one day on disk; stale valid entries can be
/// used when metadata refresh fails. No IPTV streams are touched.
actor ChannelLogoIndex {
  static let shared = ChannelLogoIndex()
  private struct Snapshot: Codable {
    let date: Date
    let logos: [String: URL]
  }
  private var snapshot: Snapshot?
  private var inFlight: Task<Snapshot?, Never>?
  private var retryAfter = Date.distantPast
  private static var cacheFile: URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("qiliu-channel-logos-v1.json")
  }

  func logos() async -> [String: URL] {
    if snapshot == nil, let file = Self.cacheFile,
      let data = try? Data(contentsOf: file),
      let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
      snapshot = saved
    }
    if let cached = snapshot, Date().timeIntervalSince(cached.date) < 86400 { return cached.logos }
    if Date() < retryAfter { return snapshot?.logos ?? [:] }
    if let existing = inFlight { return await existing.value?.logos ?? snapshot?.logos ?? [:] }
    let fetch = Task.detached(priority: .utility) { () -> Snapshot? in
      var request = URLRequest(url: URL(string: "https://iptv-org.github.io/api/logos.json")!)
      request.timeoutInterval = 20
      guard let (data, response) = try? await URLSession.shared.data(for: request),
        (response as? HTTPURLResponse)?.statusCode == 200, data.count < 20_000_000,
        let records = try? JSONDecoder().decode([ChannelLogoRecord].self, from: data)
      else { return nil }
      let logos = ChannelLogoSelection.select(records)
      guard !logos.isEmpty else { return nil }
      let saved = Snapshot(date: Date(), logos: logos)
      if let file = Self.cacheFile, let bytes = try? JSONEncoder().encode(saved) {
        try? bytes.write(to: file, options: .atomic)
      }
      return saved
    }
    inFlight = fetch
    let fetched = await fetch.value
    inFlight = nil
    if let fetched { snapshot = fetched }
    else { retryAfter = Date(timeIntervalSinceNow: 300) }
    return snapshot?.logos ?? [:]
  }
}
