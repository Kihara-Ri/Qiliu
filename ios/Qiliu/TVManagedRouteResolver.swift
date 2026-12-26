import Foundation

/// Per-player bounded cache. Catalog retrieval and manifest checks are
/// metadata-only; actual playback is always done by the existing player.
actor TVManagedRouteResolver {
  private struct CatalogCache {
    let url: URL
    let date: Date
    let catalog: TVRouteCatalog
  }
  private struct ProbeCache {
    let date: Date
    let result: PlaybackDiagnosis
  }
  private var cached: CatalogCache?
  private var probes: [URL: ProbeCache] = [:]
  private var observations: [URL: TVRouteObservation] = [:]

  static func supports(_ source: Source) -> Bool {
    guard let id = ChannelLogoSelection.catalogID(source.id) else { return false }
    return ["cctv1.cn", "cctv13.cn"].contains(id.lowercased())
  }

  func resolve(_ source: Source, quality: String, catalogURL: URL?) async throws -> Plan {
    guard Self.supports(source), let channel = ChannelLogoSelection.catalogID(source.id) else {
      return try await Resolver.resolve(source, quality: quality)
    }
    // Normal resolution remains available when a catalog is down. The
    // optional remotely managed catalog augments it; it cannot impersonate a channel.
    async let basePlan = Resolver.resolve(source, quality: quality)
    async let remote = catalog(catalogURL)
    let external = await remote
    var ids = Set<String>(), urls = Set<URL>()
    let candidates = (external ?? TVRouteCatalog.additionalPublished).forChannel(channel)
      .filter { !source.lines.contains($0.url) && ids.insert($0.id).inserted && urls.insert($0.url).inserted }
      .prefix(6)
    let outcomes = await withTaskGroup(of: (Int, PlaybackDiagnosis).self) { group in
      for (index, route) in candidates.enumerated() {
        group.addTask { (index, await self.probe(route.url)) }
      }
      var values: [Int: PlaybackDiagnosis] = [:]
      for await (index, diagnosis) in group { values[index] = diagnosis }
      return values
    }
    try Task.checkCancellation()
    var plan = try await basePlan
    var attempts: [TVRouteAttempt] = plan.lines.enumerated().map { index, url in
      let key = plan.lineQualityIDs.indices.contains(index) ? plan.lineQualityIDs[index] : "builtin-\(index)"
      let label = plan.options.first(where: { $0.id == key })?.label ?? "官方线路 \(index + 1)"
      let providerID = source.id.hasPrefix("https://tv.cctv.com/") ? "cctv" : (url.host ?? "builtin")
      return .init(id: key, providerID: providerID, label: label, url: url)
    }
    for (index, route) in candidates.enumerated() {
      guard let result = outcomes[index] else { continue }
      let label = route.provider + " · 自动"
      plan.routeDiagnostics.append(LineDiagnosis(line: plan.routeDiagnostics.count+1,
        host: route.url.host ?? "", result: result, qualityLabel: label))
      guard TVRouteOrdering.eligible(result) else { continue }
      attempts.append(.init(id: "catalog-" + route.id, providerID: "catalog-" + route.id,
        label: label, url: route.url))
    }
    let ordered = TVRouteOrdering.order(attempts, requested: quality, observations: observations)
    guard !ordered.isEmpty else { return plan }
    plan.lines = ordered.map(\.url)
    plan.lineQualityIDs = ordered.map(\.id)
    plan.options = ordered.map { Quality($0.id, $0.label) }
    plan.selected = ordered[0].id
    return plan
  }

  func observe(_ url: URL, state: TVRouteObservation.State) {
    guard !Task.isCancelled else { return }
    let now = Date()
    observations = observations.filter { now.timeIntervalSince($0.value.date) <= TVRouteOrdering.evidenceLifetime }
    if observations.count >= 100 { observations.removeAll() }
    observations[url] = .init(state: state, date: now)
  }

  private func probe(_ url: URL) async -> PlaybackDiagnosis {
    let now = Date()
    if let value = probes[url], now.timeIntervalSince(value.date) < 300 { return value.result }
    let result = await ManifestDiagnosticProbe.inspect(url, timeout: 4)
    if !Task.isCancelled {
      probes = probes.filter { now.timeIntervalSince($0.value.date) < 300 }
      if probes.count >= 100 { probes.removeAll() }
      probes[url] = .init(date: now, result: result)
    }
    return result
  }

  private func catalog(_ url: URL?) async -> TVRouteCatalog? {
    guard let url, TVManagedRoute.validHTTPS(url), url.pathExtension.lowercased() == "json" else { return nil }
    let now = Date()
    if let cached, cached.url == url, now.timeIntervalSince(cached.date) < 900 { return cached.catalog }
    do {
      var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
      request.httpShouldHandleCookies = false
      request.setValue("application/json", forHTTPHeaderField: "Accept")
      let config = URLSessionConfiguration.ephemeral
      config.timeoutIntervalForResource = 5
      let session = URLSession(configuration: config, delegate: CatalogRedirectGuard(), delegateQueue: nil)
      defer { session.invalidateAndCancel() }
      let (bytes, response) = try await session.bytes(for: request)
      guard let response = response as? HTTPURLResponse, response.statusCode == 200,
        response.mimeType?.lowercased().contains("json") == true else { throw TVRouteCatalog.CatalogError.invalid }
      var data = Data()
      for try await byte in bytes {
        try Task.checkCancellation()
        guard data.count < TVRouteCatalog.maximumBytes else { throw TVRouteCatalog.CatalogError.invalid }
        data.append(byte)
      }
      let parsed = try TVRouteCatalog.decode(data)
      cached = .init(url: url, date: now, catalog: parsed)
      return parsed
    } catch {
      // A briefly unavailable catalog cannot erase previously valid data;
      // no fallback across a changed or removed user-configured endpoint.
      if let cached, cached.url == url, now.timeIntervalSince(cached.date) < 24*3600 { return cached.catalog }
      return nil
    }
  }
}

private final class CatalogRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    let url = request.url
    completionHandler(url.map { TVManagedRoute.validHTTPS($0) && $0.host == response.url?.host
      && $0.pathExtension.lowercased() == "json" } == true ? request : nil)
  }
}
