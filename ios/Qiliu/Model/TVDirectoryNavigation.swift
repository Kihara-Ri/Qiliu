import Foundation

enum TVDirectoryPage: Hashable {
  case home
  case countries
  case region(String)
}

/// Television means a known channel identity, not every arbitrary media URL.
enum TVViewingHistory {
  static let changed = Notification.Name("QiliuTVViewingHistoryChanged")
  private static let key = "tvDirectory.recentlyWatched.v1"
  static let limit = 12

  static func read(store: UserDefaults = .standard) -> [Source] {
    guard let data = store.data(forKey: key), let list = try? JSONDecoder().decode([Source].self, from: data)
    else { return [] }
    return TVDirectoryCatalog.unique(list.filter(TVDirectoryCatalog.isTV))
  }

  static func hasPlayed(_ source: Source, in history: [Source]) -> Bool {
    history.contains { TVDirectoryCatalog.identity($0) == TVDirectoryCatalog.identity(source) && $0.lines == source.lines }
  }

  static func remove(_ source: Source, store: UserDefaults = .standard) {
    let list = read(store: store).filter { identityOf($0) != identityOf(source) }
    if let data = try? JSONEncoder().encode(list) { store.set(data, forKey: key) }
    NotificationCenter.default.post(name: changed, object: nil)
  }

  private static func identityOf(_ source: Source) -> String { TVDirectoryCatalog.identity(source) }

  /// Call after actual successful/explicit TV viewing, not after merely opening
  /// a row or buffering. The caller owns the playback success criterion.
  static func record(_ source: Source, store: UserDefaults = .standard) {
    guard TVDirectoryCatalog.isTV(source) else { return }
    // A deleted custom source cannot reappear from a stale player reconnect.
    if TVCustomSources.isCustom(source) && TVCustomSources.resolve(source, store: store) == nil { return }
    let identity = TVDirectoryCatalog.identity(source)
    let list = [source] + read(store: store).filter { TVDirectoryCatalog.identity($0) != identity }
    if let data = try? JSONEncoder().encode(Array(list.prefix(limit))) {
      store.set(data, forKey: key)
      NotificationCenter.default.post(name: changed, object: nil)
    }
  }
}

enum TVQuickRegions {
  static let limit = 6
  static let automatic = "auto"

  static func defaults(region: String?, languages: [String]) -> [String] {
    let inferred = languages.compactMap { raw -> String? in
      if let explicit = Locale(identifier: raw).region?.identifier { return explicit }
      switch Locale(identifier: raw).language.languageCode?.identifier {
      case "zh": return "CN"
      case "ja": return "JP"
      case "ko": return "KR"
      default: return nil
      }
    }
    // China/Japan are useful built-in suggestions, not an immutable profile.
    return unique([region].compactMap { $0 } + inferred + ["CN", "JP"])
  }

  static func current(_ serialized: String, locale: Locale = .current,
    languages: [String] = Locale.preferredLanguages) -> [String] {
    if serialized == automatic,
      let region = locale.region?.identifier {
      return defaults(region: region, languages: languages)
    }
    if let data = serialized.data(using: .utf8),
      let decoded = try? JSONDecoder().decode([String].self, from: data) {
      return unique(decoded)
    }
    return defaults(region: locale.region?.identifier, languages: languages)
  }

  static func encode(_ regions: [String]) -> String {
    guard let data = try? JSONEncoder().encode(unique(regions)),
      let string = String(data: data, encoding: .utf8) else { return automatic }
    return string
  }

  private static func unique(_ values: [String]) -> [String] {
    var seen = Set<String>()
    return Array(values.map { $0.uppercased() }.filter {
      $0.count == 2 && $0.allSatisfy { $0.isASCII && $0.isLetter } && seen.insert($0).inserted
    }.prefix(limit))
  }
}

struct TVRegionSummary: Identifiable {
  let code: String
  let count: Int
  var id: String { code }
}

enum TVDirectoryCatalog {
  static func identity(_ source: Source) -> String {
    ChannelLogoSelection.catalogID(source.id).map { "channel:" + $0.lowercased() } ?? source.id
  }

  static func isTV(_ source: Source) -> Bool {
    (ChannelLogoSelection.catalogID(source.id) != nil || TVCustomSources.isCustom(source)) && !source.lines.isEmpty
  }

  static func unique(_ sources: [Source]) -> [Source] {
    var seen = Set<String>()
    return sources.filter { seen.insert(identity($0)).inserted }
  }

  /// Saved entries keep their own ID, but take the directory's current lines: lines
  /// stored earlier go stale, and older versions never stored the http ones.
  static func refreshed(_ source: Source, with fresh: Source?) -> Source {
    guard let fresh, !fresh.lines.isEmpty, !TVCustomSources.isCustom(source),
      identity(source) == identity(fresh) else { return source }
    var result = source
    result.lines = fresh.lines
    return result
  }

  static func enrich(_ saved: [Source], using directory: [Source]) -> [Source] {
    let wanted = Set(saved.map(identity))
    guard !wanted.isEmpty else { return [] }
    var metadata = [String: Source]()
    for source in directory where wanted.contains(identity(source)) { if metadata[identity(source)] == nil { metadata[identity(source)] = source } }
    return unique(saved.filter(isTV)).map { source in
      guard let fresh = metadata[identity(source)] else { return source }
      if TVCustomSources.isCustom(source) { return fresh }
      var enriched = refreshed(source, with: fresh)
      enriched.avatar = source.avatar ?? fresh.avatar
      enriched.country = source.country ?? fresh.country
      enriched.categories = source.categories ?? fresh.categories
      enriched.languages = source.languages ?? fresh.languages
      enriched.aliases = source.aliases ?? fresh.aliases
      return enriched
    }
  }

  static func all(_ directory: [Source], favorites: [Source], recent: [Source]) -> [Source] {
    // 央视官方线路放不了：目录里有同一频道的其他线路时用目录的。
    let listed = Set(directory.map(identity))
    let known = unique(Source.tv.filter { !listed.contains(identity($0)) } + TVPublicSources.channels + directory)
    return unique((enrich(favorites, using: known) + enrich(recent, using: known) + known).map(TVPublicSources.preferred)).filter(isTV)
  }

  static func isCCTV(_ source: Source) -> Bool { identity(source).hasPrefix("channel:cctv") }

  /// 首页固定频道保留自己的名称，目录中有同一频道的其他线路时用目录的线路。
  static func featured(_ directory: [Source]) -> [Source] {
    Source.tv.map { fixed in refreshed(fixed, with: directory.first { identity($0) == identity(fixed) }) }
      + TVPublicSources.channels.filter { $0.country == "CN" }
  }

  static func excluding(_ sources: [Source], shown: [Source]) -> [Source] {
    let ids = Set(shown.map(identity))
    return unique(sources).filter { !ids.contains(identity($0)) }
  }

  static func regions(_ sources: [Source], preferred: [String]) -> [TVRegionSummary] {
    let grouped = Dictionary(grouping: unique(sources).compactMap { source -> String? in source.country }, by: { $0 })
    let codes = Set(grouped.keys).union(preferred)
    return codes.sorted { lhs, rhs in
      let a = preferred.firstIndex(of: lhs) ?? Int.max
      let b = preferred.firstIndex(of: rhs) ?? Int.max
      if a != b { return a < b }
      return regionName(lhs).localizedStandardCompare(regionName(rhs)) == .orderedAscending
    }.map { TVRegionSummary(code: $0, count: grouped[$0]?.count ?? 0) }
  }

  static func regionName(_ code: String) -> String {
    Locale.current.localizedString(forRegionCode: code) ?? code
  }

  static func flag(_ code: String) -> String {
    let values = code.uppercased().unicodeScalars
    guard values.count == 2, values.allSatisfy({ (65...90).contains($0.value) }) else { return "🌐" }
    return String(String.UnicodeScalarView(values.compactMap { UnicodeScalar(127462 + $0.value - 65) }))
  }

  static func channelName(_ source: Source) -> String {
    if let country = source.country, source.title.hasSuffix(" · " + country) {
      return String(source.title.dropLast(country.count + 3))
    }
    return source.title
  }

  /// Localized channel names are metadata, not playable URLs. Scope aliases
  /// to the real catalog identity so a different station is never substituted.
  static func aliases(_ source: Source) -> [String] {
    let channel = ChannelLogoSelection.catalogID(source.id)?.lowercased() ?? ""
    let names: [String]
    switch channel {
    case "tvtokyo.jp": names = ["东京台", "东京电视台", "東京テレビ", "東京電視台", "テレ東", "テレビ東京", "TV Tokyo"]
    case "tvasahi.jp": names = ["朝日电视台", "电视朝日", "テレビ朝日", "テレ朝", "TV Asahi"]
    case "fujitv.jp": names = ["富士电视台", "フジテレビ", "Fuji TV"]
    case "nhkgeneraltv.jp": names = ["NHK 综合", "NHK 総合", "NHK総合テレビ", "NHK G"]
    case "nhkworldjapan.jp": names = ["NHK World", "NHK 国际", "NHK国际台", "NHKワールド"]
    case "tokyomx.jp", "tokyomx1.jp", "tokyomx2.jp": names = ["TOKYO MX", "东京MX", "東京MX", "東京メトロポリタンテレビジョン"]
    case "weathernews.jp": names = ["Weathernews", "日本天气", "天气新闻", "ウェザーニュース"]
    default: names = []
    }
    return (source.aliases ?? []) + names
  }

  /// Only media-backed channel rows can be searched. External pages never
  /// qualify as TV channels and a failed/missing source is not replaced with a link.
  static func nativeSearch(_ raw: String, sources: [Source], favoriteIDs: Set<String>,
    recent: [String], preferred: [String]) -> [Source] {
    search(raw, sources: sources.filter(isTV), favoriteIDs: favoriteIDs, recent: recent, preferred: preferred)
  }

  /// Exact name/alias outranks prefix and substring; only tie-breaking uses
  /// explicit favorites, confirmed recent viewing and chosen local regions.
  static func search(_ raw: String, sources: [Source], favoriteIDs: Set<String>,
    recent: [String], preferred: [String]) -> [Source] {
    let query = normalize(raw)
    guard !query.isEmpty else { return [] }
    func score(_ source: Source) -> Int? {
      let names = [channelName(source), source.displayTitle] + aliases(source)
      let normalized = names.map(normalize)
      if normalized.contains(query) { return 0 }
      if normalized.contains(where: { $0.hasPrefix(query) }) { return 1 }
      if normalized.contains(where: { $0.contains(query) }) || normalize(source.id).contains(query) { return 2 }
      return nil
    }
    let ranked = unique(sources).compactMap { source -> (Source, Int)? in
      score(source).map { (source, $0) }
    }
    return ranked.sorted { lhs, rhs in
      if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
      let a = identity(lhs.0), b = identity(rhs.0)
      if favoriteIDs.contains(a) != favoriteIDs.contains(b) { return favoriteIDs.contains(a) }
      let ar = recent.firstIndex(of: a) ?? Int.max, br = recent.firstIndex(of: b) ?? Int.max
      if ar != br { return ar < br }
      let ap = lhs.0.country.flatMap { preferred.firstIndex(of: $0) } ?? Int.max
      let bp = rhs.0.country.flatMap { preferred.firstIndex(of: $0) } ?? Int.max
      if ap != bp { return ap < bp }
      let order = channelName(lhs.0).localizedStandardCompare(channelName(rhs.0))
      return order == .orderedSame ? lhs.0.id < rhs.0.id : order == .orderedAscending
    }.map { $0.0 }
  }

  static func normalize(_ value: String) -> String {
    value.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
      .filter { $0.isLetter || $0.isNumber }
  }
}
