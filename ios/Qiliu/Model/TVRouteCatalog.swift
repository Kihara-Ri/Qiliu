import Foundation

/// A maintainable catalog of explicitly attributed, user-approved public
/// broadcaster routes. Identity is exact; display names never join channels.
struct TVManagedRoute: Codable, Equatable, Sendable {
  let id: String
  let channel: String
  let provider: String
  let url: URL

  var isValid: Bool {
    Self.token(id) && Self.token(channel) && !provider.isEmpty && provider.count <= 80
      && Self.validHTTPS(url) && url.pathExtension.lowercased() == "m3u8"
  }

  static func token(_ value: String) -> Bool {
    !value.isEmpty && value.count <= 96 && value.allSatisfy {
      $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0))
    }
  }

  static func validHTTPS(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased(), host.contains("."), !host.hasSuffix(".local"),
      !host.hasSuffix(".localhost"), host.contains(where: { $0.isLetter }),
      !host.contains(":") else { return false }
    return url.absoluteString.count <= 2048 && url.scheme == "https"
      && url.user == nil && url.password == nil && url.query == nil && url.fragment == nil
      && (url.port == nil || url.port == 443)
  }
}

struct TVRouteCatalog: Codable, Equatable, Sendable {
  let version: Int
  let routes: [TVManagedRoute]
  static let maximumBytes = 128 * 1024
  static let maximumRoutes = 100
  static let preferenceKey = "tvDirectory.trustedRouteCatalog.v1"
  static func configuredAddress(store: UserDefaults, bundle: Bundle = .main) -> String {
    store.string(forKey: preferenceKey)
      ?? (bundle.object(forInfoDictionaryKey: "QiliuTVRouteCatalogURL") as? String ?? "")
  }

  static func decode(_ bytes: Data) throws -> TVRouteCatalog {
    guard bytes.count <= maximumBytes else { throw CatalogError.invalid }
    let body = try JSONDecoder().decode(Self.self, from: bytes)
    guard body.version == 1, body.routes.count <= maximumRoutes else { throw CatalogError.invalid }
    var ids = Set<String>(), urls = Set<String>()
    let valid = body.routes.filter { route in
      route.isValid && ids.insert(route.channel.lowercased() + ":" + route.id).inserted
        && urls.insert(route.channel.lowercased() + ":" + route.url.absoluteString).inserted
    }
    return .init(version: 1, routes: valid)
  }

  func forChannel(_ channel: String) -> [TVManagedRoute] {
    routes.filter { $0.channel.lowercased() == channel.lowercased() }
  }

  enum CatalogError: Error { case invalid }

  // These are published by the named broadcaster itself, not arbitrary relay
  // lists. They are candidates, not promises of access or playable pictures.
  static let additionalPublished = TVRouteCatalog(version: 1, routes: [
    .init(id: "rthk33", channel: "CCTV1.cn", provider: "港台 33",
      url: URL(string: "https://rthktv33-vos-live.akamaized.net/Content/HLS/Live/channel(rthk_ch33)/index.m3u8")!),
    .init(id: "tdm71", channel: "CCTV1.cn", provider: "澳广视 71",
      url: URL(string: "https://live3.tdm.com.mo/cgtn/cgtn71/playlist.m3u8")!)
  ])
}

struct TVRouteAttempt: Equatable, Sendable {
  let id: String
  let providerID: String
  let label: String
  let url: URL
}

struct TVRouteObservation: Codable, Equatable, Sendable {
  enum State: String, Codable, Sendable { case picture, failed }
  let state: State
  let date: Date
}

enum TVRouteOrdering {
  static let evidenceLifetime: TimeInterval = 30 * 60
  static let maximumAttempts = 8

  static func eligible(_ value: PlaybackDiagnosis) -> Bool {
    TVEngineFallbackPolicy.manifestAllowsCompatibility(value)
  }

  /// Favor recent local picture evidence, then untested lines, then failures.
  /// Spread comparable choices across independent providers before retrying
  /// other resolutions from the same origin.
  static func order(_ routes: [TVRouteAttempt], requested: String,
    observations: [URL: TVRouteObservation], now: Date = Date()) -> [TVRouteAttempt] {
    func rank(_ route: TVRouteAttempt) -> Int {
      if route.id == requested { return -1 }
      guard let value = observations[route.url], now.timeIntervalSince(value.date) >= 0,
        now.timeIntervalSince(value.date) <= evidenceLifetime else { return 1 }
      return value.state == .picture ? 0 : 2
    }
    var seen = Set<URL>()
    let unique = routes.filter { seen.insert($0.url).inserted }
    var result: [TVRouteAttempt] = []
    for rankValue in -1...2 {
      let group = unique.filter { rank($0) == rankValue }
      var queues: [String: [TVRouteAttempt]] = [:]
      var providers: [String] = []
      for route in group {
        if queues[route.providerID] == nil { providers.append(route.providerID) }
        queues[route.providerID, default: []].append(route)
      }
      while providers.contains(where: { !(queues[$0] ?? []).isEmpty }) {
        for provider in providers where !(queues[provider] ?? []).isEmpty {
          result.append(queues[provider]!.removeFirst())
        }
      }
    }
    return Array(result.prefix(maximumAttempts))
  }
}
