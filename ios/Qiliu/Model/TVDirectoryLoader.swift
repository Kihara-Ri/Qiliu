import Foundation

enum TVDirectoryStorage {
  static var defaults: UserDefaults {
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-uiTest") {
        return UserDefaults(suiteName: "QiliuUITests")!
      }
    #endif
    return .standard
  }
}

/// Coalesces searches and the TV page, so first-ever keyword input also loads
/// the entire directory, without another network task per keystroke.
actor TVDirectoryLoader {
  static let shared = TVDirectoryLoader()
  private var cached: [Source]?
  private var inFlight: Task<[Source], Error>?

  func load() async throws -> [Source] {
    if let cached { return cached }
    if let existing = inFlight { return try await existing.value }
    let request = Task.detached(priority: .utility) {
      #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-uiTest") && (args.contains("-tvNavigationFixture") || args.contains("-tvDiagnosticsFixture")) {
          return Self.fixture()
        }
        if PickerFixture.enabled { return PickerFixture.channels }
      #endif
      return try await Directory.load()
    }
    inFlight = request
    defer { inFlight = nil }
    let result = try await request.value
    cached = result
    return result
  }

  #if DEBUG
  private static func fixture() -> [Source] {
    func item(_ id: String, _ title: String, _ country: String, _ language: String, _ category: String,
      aliases: [String] = []) -> Source {
      Source(title: title, id: "iptv:" + id,
        lines: [URL(string: "https://example.invalid/fixture.m3u8")!],
        country: country, categories: [category], languages: [language], aliases: aliases)
    }
    return [
      item("Fixture.jp", "日本测试频道", "JP", "jpn", "news", aliases: ["Japan Fixture"]),
      item("TVTokyo.jp", "TV Tokyo", "JP", "jpn", "general", aliases: ["テレビ東京"]),
      item("FixtureUS.us", "American Fixture", "US", "eng", "general"),
      item("FixtureFR.fr", "French Fixture", "FR", "fra", "music"),
      item("FixtureCN.cn", "地方测试频道", "CN", "zho", "general")
    ]
  }
  #endif
}
