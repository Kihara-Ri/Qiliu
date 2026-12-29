import Foundation
import ImageIO
import UIKit

/// Bounds decoded artwork and avoids refetching as LazyVStack rows leave/re-enter.
/// Raster data only: no HTML/SVG rendering, media fetching or script execution.
actor ChannelLogoImageStore {
  static let shared = ChannelLogoImageStore()
  private let cache = NSCache<NSURL, UIImage>()
  private var failures = [URL: Date]()
  private var pending = [URL: Task<UIImage?, Never>]()
  private let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 0)
    config.httpMaximumConnectionsPerHost = 4
    config.timeoutIntervalForResource = 15
    return URLSession(configuration: config, delegate: LogoRedirectGuard(), delegateQueue: nil)
  }()

  private init() {
    cache.countLimit = 180
    cache.totalCostLimit = 32 * 1024 * 1024
  }

  func image(_ url: URL) async -> UIImage? {
    guard ChannelLogoSelection.safeURL(url.absoluteString) != nil else { return nil }
    if let cached = cache.object(forKey: url as NSURL) { return cached }
    if let until = failures[url], until > Date() { return nil }
    if let load = pending[url] { return await load.value }
    let transport = session
    let load = Task.detached(priority: .utility) { () -> UIImage? in
      var request = URLRequest(url: url)
      request.timeoutInterval = 10
      request.httpShouldHandleCookies = false
      guard let (bytes, response) = try? await transport.bytes(for: request),
        let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
        http.expectedContentLength <= 2_000_000,
        ChannelLogoSelection.safeURL(http.url?.absoluteString ?? "") != nil,
        http.mimeType?.hasPrefix("image/") == true
      else { return nil }
      var data = Data()
      do {
        for try await byte in bytes {
          guard data.count < 2_000_000 else { return nil }
          data.append(byte)
        }
      } catch { return nil }
      guard let source = CGImageSourceCreateWithData(data as CFData,
        [kCGImageSourceShouldCache: false] as CFDictionary),
        let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 192,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
      else { return nil }
      return UIImage(cgImage: thumbnail)
    }
    pending[url] = load
    let value = await load.value
    pending[url] = nil
    if let value {
      cache.setObject(value, forKey: url as NSURL,
        cost: Int(value.size.width * value.size.height * 4))
    } else {
      failures = failures.filter { $0.value > Date() }
      if failures.count >= 250 { failures.removeAll() }
      failures[url] = Date(timeIntervalSinceNow: 300)
    }
    return value
  }
}

private final class LogoRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(_ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
    completionHandler(ChannelLogoSelection.safeURL(request.url?.absoluteString ?? "") != nil ? request : nil)
  }
}
