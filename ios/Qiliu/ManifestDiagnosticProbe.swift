import Foundation

/// User-initiated network inspection of HLS manifests only. Never follows
/// segment, media, key or license URIs inside the manifest.
enum ManifestDiagnosticProbe {
  static func inspect(_ url: URL, timeout: TimeInterval = 8) async -> PlaybackDiagnosis {
    // 系统只对媒体播放放开 http，清单文本检查仍走 https。
    if url.scheme == "http" { return .unknown("未加密的 http 线路只在播放时检查。") }
    guard url.scheme == "https", url.pathExtension.lowercased() == "m3u8",
      url.user == nil, url.password == nil else { return .notHLS }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
    request.httpShouldHandleCookies = false
    request.setValue("application/vnd.apple.mpegurl, application/x-mpegURL, text/plain", forHTTPHeaderField: "Accept")
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = min(12, timeout + 1)
    let session = URLSession(configuration: config, delegate: ManifestRedirectGuard(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    do {
      let (bytes, response) = try await session.bytes(for: request)
      guard let http = response as? HTTPURLResponse else { return .unknown("未收到 HTTP 响应。") }
      let status = http.statusCode
      let mime = http.mimeType?.lowercased() ?? ""
      let textMime = mime.hasPrefix("text/") || mime.contains("mpegurl")
        || mime == "application/json" || mime == "application/xml"
      guard textMime else {
        return (200...299).contains(status)
          ? .manifest("HTTP \(status) 未声明可识别的文本清单类型，未读取响应内容。")
          : .http(status)
      }
      let limit = 128 * 1024
      var data = Data()
      var truncated = false
      for try await byte in bytes {
        try Task.checkCancellation()
        if data.count == limit { truncated = true; break }
        data.append(byte)
      }
      guard let text = String(data: data, encoding: .utf8) else {
        return .manifest("HTTP \(status) 返回非 UTF-8 文本。")
      }
      return PlaybackDiagnosis.inspectManifest(text, status: status, truncated: truncated)
    } catch {
      return PlaybackDiagnosis.classify(error: error)
    }
  }
}

private final class ManifestRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    // A redirect can unexpectedly point at a segment or a license endpoint.
    // Restrict manual probes to another explicit HTTPS playlist.
    let url = request.url
    completionHandler(url?.scheme == "https" && url?.pathExtension.lowercased() == "m3u8"
      && url?.user == nil && url?.password == nil ? request : nil)
  }
}
