import AVFoundation
import Foundation
import UniformTypeIdentifiers

/// AVFoundation requests the media playlist through its own delegate.
/// Segment URLs stay on the public HTTPS CDN and go directly to AVPlayer.
// AVFoundation invokes both callbacks on queue. Only that queue touches tasks.
final class HuyaPlaylist: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
  private let feed: LiveFeed
  private let refresh: Task<Void, Never>
  deinit { refresh.cancel() }
  private let queue = DispatchQueue(label: "Qiliu.HLS")
  private var tasks = [ObjectIdentifier: Task<Void, Never>]()
  let asset: AVURLAsset

  init(room: Source, url: URL, quality: String) {
    let current = LiveFeed(room: room, url: url, quality: quality)
    feed = current
    refresh = Task {
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(2)) } catch { break }
        _ = try? await current.load()
      }
    }
    asset = AVURLAsset(url: URL(string: "qiliu-hls://live/\(UUID().uuidString).m3u8")!)
    super.init()
    asset.resourceLoader.setDelegate(self, queue: queue)
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader,
    shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
  ) -> Bool {
    guard request.request.url == asset.url else { return false }
    let id = ObjectIdentifier(request)
    tasks[id] = Task { [feed, weak self] in
      let result: Result<Data, Error>
      do { result = .success(try await feed.load()) } catch { result = .failure(error) }
      guard !Task.isCancelled else { return }
      self?.queue.async { [weak self] in
        guard self?.tasks.removeValue(forKey: id) != nil, !request.isCancelled else { return }
        switch result {
        case .failure(let error): request.finishLoading(with: error)
        case .success(let data):
          request.contentInformationRequest?.contentType =
            UTType(filenameExtension: "m3u8")?.identifier
          request.contentInformationRequest?.contentLength = Int64(data.count)
          request.contentInformationRequest?.isByteRangeAccessSupported = false
          if let read = request.dataRequest {
            let start = min(data.count, max(0, Int(read.currentOffset)))
            let end =
              read.requestsAllDataToEndOfResource
              ? data.count : start + min(read.requestedLength, data.count - start)
            read.respond(with: data.subdata(in: start..<end))
          }
          request.finishLoading()
        }
      }
    }
    return true
  }

  func resourceLoader(
    _ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest
  ) {
    tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel()
  }
}

private actor LiveFeed {
  let room: Source
  let quality: String
  var url: URL
  // A platform window may contain only three TS entries. Retain a bounded
  // contiguous history of addresses so a late refresh need not rewind playback.
  private var history = [Int: String]()
  private var discontinuity = ""
  private var pending: Task<Data, Error>?
  private var lastSequence = -1
  private var lastUpdate = Date.distantPast
  private var last: Data?
  init(room: Source, url: URL, quality: String) {
    self.room = room
    self.url = url
    self.quality = quality
  }

  func load() async throws -> Data {
    if let last, Date().timeIntervalSince(lastUpdate) < 1.5 { return last }
    if let pending { return try await pending.value }
    let task = Task { try await update() }
    pending = task
    defer { pending = nil }
    return try await task.value
  }

  private func update() async throws -> Data {
    for attempt in 0...1 {
      if attempt == 1 {
        guard let roomID = URL(string: room.id)?.lastPathComponent,
          let fresh = try? await Resolver.huya(room, roomID, quality)
        else { break }
        guard let renewed = fresh.lines.first(where: { $0.host == url.host && $0.path == url.path })
        else { break }
        url = renewed
      }
      let base = url
      guard
        let (data, _) = try? await Resolver.request(
          base.absoluteString,
          headers: ["Referer": "https://www.huya.com/", "Cache-Control": "no-cache"], timeout: 4),
        data.count < 256 * 1024, let text = String(data: data, encoding: .utf8),
        text.hasPrefix("#EXTM3U")
      else { continue }
      var sequence = -1
      var entries = [String]()
      var duration = ""
      var epoch = ""
      var target = ""
      for raw in text.split(whereSeparator: \.isNewline) {
        let line = String(raw)
        if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
          sequence = Int(line.dropFirst(22)) ?? -1
        } else if line.hasPrefix("#EXT-X-TARGETDURATION:") {
          target = line
        } else if line.hasPrefix("#EXT-X-DISCONTINUITY-SEQUENCE:") {
          epoch = line
        } else if line.hasPrefix("#EXTINF:") {
          duration = line
        } else if line.hasPrefix("#") {
          guard line == "#EXTM3U" || line.hasPrefix("#EXT-X-VERSION:") else {
            throw Issue("不兼容的虎牙播放列表")
          }
        } else {
          guard !duration.isEmpty, let segment = URL(string: line, relativeTo: base)?.absoluteURL,
            segment.scheme == "https", segment.host == base.host
          else { throw Issue("虎牙分片地址无效") }
          entries.append(duration + "\n" + segment.absoluteString)
          duration = ""
        }
      }
      guard (0...Int.max - 4096).contains(sequence), !target.isEmpty,
        (1...100).contains(entries.count), sequence >= lastSequence
      else { continue }
      if sequence > lastSequence {
        if epoch != discontinuity || sequence > (history.keys.max() ?? -1) + 1 {
          history.removeAll()
        }
        discontinuity = epoch
        for (i, entry) in entries.enumerated() where history[sequence + i] == nil {
          history[sequence + i] = entry
        }
        let end = sequence + entries.count - 1
        history = history.filter { $0.key >= end - 8 && $0.key <= end }
        let first = history.keys.min() ?? sequence
        let lines =
          ["#EXTM3U", "#EXT-X-VERSION:3", target, "#EXT-X-MEDIA-SEQUENCE:\(first)", epoch].filter {
            !$0.isEmpty
          } + (first...end).compactMap { history[$0] }
        lastSequence = sequence
        lastUpdate = Date()
        last = Data((lines.joined(separator: "\n") + "\n").utf8)
      }
      if Date().timeIntervalSince(lastUpdate) < 10, let last { return last }
    }
    if Date().timeIntervalSince(lastUpdate) < 10, let last { return last }
    throw Issue("虎牙播放列表未更新")
  }
}
