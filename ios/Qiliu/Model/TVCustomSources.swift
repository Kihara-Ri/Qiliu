import Foundation

enum TVCustomSources {
  static let key = "tvDirectory.customSources.v1"
  static let changed = Notification.Name("QiliuCustomTVSourcesChanged")
  static let maximumSources = 200
  static let maximumFileBytes = 1_000_000

  struct ImportResult {
    var sources: [Source]
    var rejected: Int
    var duplicates: Int
  }

  static func isCustom(_ source: Source) -> Bool { source.id.hasPrefix("customTV:") }

  static func read(store: UserDefaults = .standard) -> [Source] {
    guard let bytes = store.data(forKey: key), let entries = try? JSONDecoder().decode([Source].self, from: bytes)
    else { return [] }
    return entries.filter(isCustom)
  }

  /// Playback resume can call this to resolve edited custom URLs and avoid
  /// reviving a source that the user has deleted. Non-custom sources pass through.
  static func resolve(_ source: Source, store: UserDefaults = .standard) -> Source? {
    guard isCustom(source) else { return source }
    return read(store: store).first { $0.id == source.id }
  }

  static func save(_ entries: [Source], store: UserDefaults = .standard) {
    guard let bytes = try? JSONEncoder().encode(Array(entries.filter(isCustom).prefix(maximumSources))) else { return }
    store.set(bytes, forKey: key)
    NotificationCenter.default.post(name: changed, object: nil)
  }

  static func validatedURL(_ value: String) -> URL? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.count <= 4096, !text.contains(where: \.isWhitespace),
      let url = URL(string: text), url.scheme == "https", let host = url.host, !host.isEmpty,
      url.user == nil, url.password == nil else { return nil }
    return url
  }

  static func entry(name: String, url: URL, country: String, categories: String,
    existingID: String? = nil) -> Source? {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, title.count <= 100, validatedURL(url.absoluteString) != nil else { return nil }
    let category = categories.trimmingCharacters(in: .whitespacesAndNewlines)
    return Source(title: title, id: existingID ?? "customTV:" + UUID().uuidString,
      lines: [url], country: country.isEmpty ? nil : country,
      categories: category.isEmpty ? nil : [String(category.prefix(60))])
  }

  static func duplicate(_ source: Source, in entries: [Source]) -> Bool {
    entries.contains { $0.id != source.id && $0.lines.first == source.lines.first }
  }

  /// Parse user-selected local channel lists, never HLS media/master playlists.
  /// Do not fetch URLs in the list or import segment/key/license lines.
  static func parseM3U(_ data: Data, existing: [Source], defaultCountry: String = "") throws -> ImportResult {
    guard data.count <= maximumFileBytes else { throw Issue("M3U 文件超过 1 MB") }
    guard let raw = String(data: data, encoding: .utf8) else { throw Issue("请选择 UTF-8 M3U 文件") }
    let text = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
    let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    guard !lines.contains(where: { $0.hasPrefix("#EXT-X-") }) else {
      throw Issue("这是 HLS 播放清单，不是频道列表；不会导入媒体分片")
    }
    guard lines.first == "#EXTM3U" || lines.first?.hasPrefix("#EXTM3U ") == true else {
      throw Issue("不是 M3U 频道列表")
    }
    var result = ImportResult(sources: [], rejected: 0, duplicates: 0)
    var title: String?
    var category = ""
    var seen = Set(existing.compactMap { $0.lines.first?.absoluteString })
    for line in lines.dropFirst() {
      if line.hasPrefix("#EXTINF:") {
        // The display name follows the first comma outside quoted attributes.
        var insideQuote = false
        var separator: String.Index?
        for index in line.indices {
          if line[index] == "\"" { insideQuote.toggle() }
          if line[index] == "," && !insideQuote { separator = index; break }
        }
        title = separator.map { String(line[line.index(after: $0)...]).trimmingCharacters(in: .whitespaces) }
        category = ""
        if let start = line.range(of: "group-title=\""),
          let end = line[start.upperBound...].firstIndex(of: "\"") {
          category = String(line[start.upperBound..<end])
        }
        continue
      }
      if line.isEmpty || line.hasPrefix("#") { continue }
      defer { title = nil; category = "" }
      guard let url = validatedURL(line), let name = title, !name.isEmpty,
        let source = entry(name: String(name.prefix(100)), url: url, country: defaultCountry, categories: category) else {
        result.rejected += 1; continue
      }
      guard seen.insert(url.absoluteString).inserted else { result.duplicates += 1; continue }
      guard existing.count + result.sources.count < maximumSources else { result.rejected += 1; continue }
      result.sources.append(source)
    }
    return result
  }
}
