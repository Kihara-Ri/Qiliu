import AVKit
import SwiftUI

@MainActor
final class Playback: ObservableObject {
  let player = AVPlayer()
  @Published private(set) var current: Source?
  /// 当前直播这一场的标题；电视频道没有。
  @Published private(set) var headline = ""
  /// 刚取消的收藏，几秒内可以撤销。
  @Published private(set) var removedFavorite: (source: Source, index: Int)?
  @Published private(set) var message = ""
  @Published private(set) var failed = false
  @Published private(set) var lines = [URL]()
  @Published private(set) var lineDiagnostics = [LineDiagnosis]()
  @Published private(set) var manifestDiagnostics = [LineDiagnosis]()
  @Published private(set) var resolutionDiagnostic: PlaybackDiagnosis?
  @Published private(set) var probingManifests = false
  @Published private(set) var displayReady = false
  @Published var diagnosticsOpen = false
  @Published private(set) var index = 0
  @Published var isPaused = false
  @Published private(set) var favorites: [Source]
  @Published var muted: Bool {
    didSet {
      player.isMuted = muted
      defaults.set(muted, forKey: "muted")
    }
  }
  @Published var options = [Quality]()
  @Published var selected = ""
  @Published var hasDetails = false
  private(set) var details = "" {
    didSet { if hasDetails == details.isEmpty { hasDetails = !details.isEmpty } }
  }
  @Published var notice = ""
  @Published var statuses = [String: String]()
  @Published private(set) var unavailable = [String: TVAvailability.Record]()
  @Published var volume: Float {
    didSet {
      player.volume = volume
      defaults.set(volume, forKey: "volume")
    }
  }
  @Published var resume: Bool { didSet { defaults.set(resume, forKey: "resume") } }
  private let defaults: UserDefaults
  private var session: Task<Void, Never>?
  private var manifestTask: Task<Void, Never>?
  private var probedAt = [String: Date]()
  /// 频道目录里的现行线路，按频道归并；旧收藏和续播据此换成新线路。
  @Published private var directory = [String: Source]()
  private var audioObservers: [NSObjectProtocol] = []

  init() {
    var store = UserDefaults.standard
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-uiTest") {
        store = UserDefaults(suiteName: "QiliuUITests")!
        store.removePersistentDomain(forName: "QiliuUITests")
      }
    #endif
    defaults = store
    favorites =
      store.data(forKey: "favorites").flatMap { try? JSONDecoder().decode([Source].self, from: $0) }
      ?? []
    volume = store.object(forKey: "volume") as? Float ?? 1
    resume = store.object(forKey: "resume") as? Bool ?? true
    muted = store.bool(forKey: "muted")
    let canonicalFavorites = TVDirectoryCatalog.unique(favorites.map(TVPublicSources.preferred))
    if canonicalFavorites != favorites {
      favorites = canonicalFavorites
      store.set(try? JSONEncoder().encode(canonicalFavorites), forKey: "favorites")
    }
    player.isMuted = muted
    player.volume = volume
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    try? AVAudioSession.sharedInstance().setActive(true)
    LivePresence.shared.configureRemoteCommands(
      onPlay: { [weak self] in self?.setPaused(false) },
      onPause: { [weak self] in self?.setPaused(true) },
      onToggle: { [weak self] in
        guard let self else { return }
        self.setPaused(!self.isPaused)
      }
    )
    observeAudioSession()
    #if DEBUG
      let args = ProcessInfo.processInfo.arguments
      if PickerFixture.enabled {
        favorites = PickerFixture.streamers + [Source.tv[0]]
        statuses = PickerFixture.statuses
        unavailable = PickerFixture.unavailable
        current = PickerFixture.streamers[0]
        TVViewingHistory.record(PickerFixture.seenChannel, store: TVDirectoryStorage.defaults)
        if let video = PickerFixture.video {
          player.replaceCurrentItem(with: AVPlayerItem(url: video))
          player.isMuted = true
          player.play()
        }
        return
      }
      if args.contains("-uiTest"), args.contains("-liveAlertFixture") {
      favorites = [
        Source(title: "测试主播 A", id: "https://www.huya.com/10000000001"),
        Source(title: "测试主播 B", id: "https://live.bilibili.com/10000000002")
      ]
      statuses = Dictionary(uniqueKeysWithValues: favorites.map { ($0.id, "未开播") })
      return
    }
    if args.contains("-uiTest"), args.contains("-cctvPlaybackFailureFixture") {
      play(Source.tv[0])
      return
    }
    if args.contains("-uiTest"), args.contains("-tvDiagnosticsFixture") {
      current = Source(title: "诊断测试频道", id: "iptv:Fixture.jp",
        lines: [URL(string: "https://example.invalid/fixture.m3u8")!], country: "JP")
      failed = true
      message = "HTTP 403"
      lineDiagnostics = [LineDiagnosis(line: 1, host: "example.invalid", result: .http(403))]
      return
    }
    if args.contains("-uiTest"), args.contains("-audit") {
        player.isMuted = true
        Task { await self.audit() }
        return
      }
      if args.contains("-uiTest"), let i = args.firstIndex(of: "-playSource"), i + 1 < args.count,
        let source = try? Source.parse(args[i + 1])
      {
        muted = true
        player.isMuted = true
        play(source)
        return
      }
    #endif
    unavailable = TVAvailability.read(store: store)
    if resume, let data = store.data(forKey: "last"),
      let last = try? JSONDecoder().decode(Source.self, from: data), TVAvailability.blocked(last) == nil
    {
      play(last)
    }
  }

  func toggle(_ source: Source) {
    if let i = favorites.firstIndex(where: { $0.id == source.id }) {
      removedFavorite = (favorites.remove(at: i), i)
    } else {
      favorites.insert(source, at: 0)
      removedFavorite = nil
    }
    saveFavorites()
  }

  /// 放回原来的位置。
  func undoRemoveFavorite() {
    guard let removed = removedFavorite else { return }
    removedFavorite = nil
    guard !favorites.contains(where: { $0.id == removed.source.id }) else { return }
    favorites.insert(removed.source, at: min(removed.index, favorites.count))
    saveFavorites()
  }

  func dismissRemovedFavorite() { removedFavorite = nil }

  private func saveFavorites() {
    defaults.set(try? JSONEncoder().encode(favorites), forKey: "favorites")
  }

  func refreshFavorite(_ source: Source) async {
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-liveAlertFixture") || PickerFixture.enabled { return }
    #endif
    guard source.lines.isEmpty, let info = try? await Resolver.resolve(source, metadata: true),
      !Task.isCancelled, let i = favorites.firstIndex(where: { $0.id == source.id })
    else { return }
    statuses[source.id] = info.replay ? "回放" : info.live.map { $0 ? "直播中" : "未开播" }
    if favorites[i] != info.source {
      favorites[i] = info.source
      defaults.set(try? JSONEncoder().encode(favorites), forKey: "favorites")
    }
  }

  deinit {
    for token in audioObservers {
      NotificationCenter.default.removeObserver(token)
    }
  }

  private func observeAudioSession() {
    let center = NotificationCenter.default
    audioObservers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] note in
        guard let self,
          let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
          let type = AVAudioSession.InterruptionType(rawValue: rawType)
        else { return }
        Task { @MainActor in
          switch type {
          case .began:
            if !self.isPaused {
              self.isPaused = true
              self.syncPresence()
            }
          case .ended:
            let rawOptions = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume),
              self.current != nil, !self.failed
            {
              self.setPaused(false)
            }
          @unknown default:
            break
          }
        }
      }
    )
    audioObservers.append(
      center.addObserver(
        forName: AVAudioSession.routeChangeNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] note in
        guard let self,
          let rawReason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
          AVAudioSession.RouteChangeReason(rawValue: rawReason) == .oldDeviceUnavailable
        else { return }
        Task { @MainActor in
          if self.current != nil, !self.isPaused {
            self.setPaused(true)
          }
        }
      }
    )
  }

  func setPaused(_ paused: Bool) {
    if !paused, player.currentItem == nil, let source = current, session == nil {
      play(source)
      return
    }
    if paused {
      player.pause()
      isPaused = true
    } else {
      player.play()
      isPaused = false
    }
    syncPresence()
  }

  func syncPresence() {
    let activelyWatching =
      current != nil && !isPaused && !failed && UIApplication.shared.applicationState == .active
    UIApplication.shared.isIdleTimerDisabled = activelyWatching
    let ice = defaults.bool(forKey: "ice")
    let quality = options.first(where: { $0.id == selected })?.label ?? "自动"
    let status: String
    let live: Bool
    if failed {
      status = failureLabel ?? "连接失败"
      live = false
    } else if !message.isEmpty {
      status = "正在连接"
      live = false
    } else if isPaused {
      status = "已暂停"
      live = false
    } else {
      status = "直播中"
      live = true
    }
    LivePresence.shared.update(
      source: current,
      status: status,
      quality: quality,
      isLive: live,
      isPaused: isPaused,
      accentIce: ice
    )
  }

  func adoptDirectory(_ sources: [Source]) {
    guard directory.isEmpty, !sources.isEmpty else { return }
    directory = Dictionary(sources.map { (TVDirectoryCatalog.identity($0), $0) }, uniquingKeysWith: { a, _ in a })
  }

  private func loadDirectory() async {
    guard directory.isEmpty, let sources = try? await TVDirectoryLoader.shared.load() else { return }
    adoptDirectory(sources)
  }

  /// 实际会播放的频道：发布方线路优先，其余用目录里的现行线路。
  private func effective(_ source: Source) -> Source {
    let preferred = TVPublicSources.preferred(source)
    if TVPublicSources.channels.contains(where: { $0.id == preferred.id }) { return preferred }
    return TVDirectoryCatalog.refreshed(preferred, with: directory[TVDirectoryCatalog.identity(preferred)])
  }

  func play(_ requestedSource: Source, start: Int = 0, quality: String? = nil) {
    // Reuse a custom channel's current metadata, not an old URL from a
    // previously saved history or resume entry. Never revive a deleted source.
    guard let resolvedSource = TVCustomSources.resolve(requestedSource, store: defaults) else {
      if current == nil { defaults.removeObject(forKey: "last") }
      notice = "此自定义频道已删除"
      return
    }
    let source = effective(resolvedSource)
    let wanted = quality ?? (source.id == current?.id ? selected : "")
    manifestTask?.cancel()
    probingManifests = false
    manifestDiagnostics = []
    lineDiagnostics = []
    displayReady = false
    resolutionDiagnostic = nil
    diagnosticsOpen = false
    options = []
    selected = ""
    notice = ""
    details = ""
    if source.id != current?.id { headline = "" }
    isPaused = false
    session?.cancel()
    player.replaceCurrentItem(with: nil)
    current = source
    index = 0
    lines = []
    failed = false
    if TVAvailability.blocked(source) != nil, directory.isEmpty {
      // 官方线路放不了，先看目录里有没有同一频道的其他线路。
      message = "正在查找可用线路…"
      syncPresence()
      session = Task {
        await loadDirectory()
        guard !Task.isCancelled else { return }
        if TVAvailability.blocked(effective(source)) == nil { play(source) } else { showBlocked(source) }
      }
      return
    }
    if TVAvailability.blocked(source) != nil {
      session = nil
      showBlocked(source)
      return
    }
    message = "正在连接…"
    syncPresence()
    session = Task {
      do {
        let isHuya = source.id.hasPrefix("https://www.huya.com/")
        var renewals = 0
        var first = start
        var lastRecovery = Date.distantPast
        let limit = isHuya ? 4 : 1
        while renewals <= limit {
          try Task.checkCancellation()
          // 保存的线路全部失败后，再用目录里的现行线路试一轮。
          if renewals > 0, TVDirectoryCatalog.isTV(source) { await loadDirectory() }
          try Task.checkCancellation()
          let resolved = try await Resolver.resolve(effective(source), quality: wanted)
          try Task.checkCancellation()
          // Persist the room identity, never a short-lived CDN URL.
          let saved = resolved.source
          options = resolved.options
          selected = resolved.selected
          if resolved.replay { notice = "正在播放回放" }
          if !wanted.isEmpty && selected != wanted { notice = "该画质暂不可用，已使用平台返回的画质" }
          current = saved
          headline = resolved.headline
          lines = resolved.lines
          syncPresence()
          for offset in 0..<min(lines.count, 5) {
            try Task.checkCancellation()
            index = (first + offset) % lines.count
            message = "正在连接线路 \(index + 1)…"
            syncPresence()
            let progressed = try await watch(lines[index], source: saved, replay: resolved.replay)
            // After an established Huya stream stops, refetch the public HLS URLs
            // before trying other CDNs with the same stale lease.
            if isHuya && progressed {
              first = index
              if Date().timeIntervalSince(lastRecovery) > 120 { renewals = 0 }
              lastRecovery = Date()
              break
            }
          }
          renewals += 1
          if renewals <= limit {
            message = "正在重新连接…"
            try await Task.sleep(for: .seconds(min(renewals, 4)))
          }
        }
        throw Issue("线路暂时不可用，请重试或换台")
      } catch {
        guard !Task.isCancelled else { return }
        player.replaceCurrentItem(with: nil)
          if let report = lineDiagnostics.last, !report.result.isPositive,
          report.result != .connecting {
          message = report.result.title
        } else {
          let diagnostic: PlaybackDiagnosis
          if let issue = error as? Issue {
            let raw = issue.localizedDescription
            if let range = raw.range(of: "HTTP "), let status = Int(raw[range.upperBound...].prefix(while: \.isNumber)),
              (400...599).contains(status) {
              diagnostic = .http(status)
            } else {
              diagnostic = .unavailable(raw)
            }
          } else {
            diagnostic = PlaybackDiagnosis.classify(error: error)
          }
          resolutionDiagnostic = diagnostic
          message = diagnostic.title
        }
        failed = true
        if let result = resolutionDiagnostic ?? lineDiagnostics.last?.result { markUnavailable(source, result) }
        syncPresence()
      }
    }
  }

  private func showBlocked(_ source: Source) {
    guard let blocked = TVAvailability.blocked(source) else { return }
    failed = true
    message = blocked.detail
    resolutionDiagnostic = .protected(blocked.detail)
    syncPresence()
  }

  /// 列表据此置灰并写明原因；nil 表示没有已知问题，不代表一定能播。
  func unavailability(_ source: Source) -> TVUnavailability? {
    guard source.isTelevision else { return nil }
    return TVAvailability.current(effective(source), in: unavailable)
  }

  /// 播放失败时的状态短语：官方加密这类固定限制不叫「连接失败」。
  var failureLabel: String? {
    guard failed else { return nil }
    return current.flatMap(TVAvailability.blocked) == nil ? "连接失败" : "无法播放"
  }

  private func markUnavailable(_ source: Source, _ result: PlaybackDiagnosis) {
    guard TVDirectoryCatalog.isTV(source), let reason = TVAvailability.reason(for: result) else { return }
    setUnavailable(source, reason, fromProbe: false)
  }

  private func setUnavailable(_ source: Source, _ reason: TVUnavailability?, fromProbe: Bool) {
    let id = TVDirectoryCatalog.identity(source)
    if reason == nil && unavailable[id] == nil { return }
    unavailable[id] = reason.map {
      TVAvailability.Record(reason: $0, lines: effective(source).lines, date: Date(), fromProbe: fromProbe)
    }
    TVAvailability.save(unavailable, store: defaults)
  }

  /// 后台读一遍常用频道的清单，把源站已经失效的提前置灰。只读清单文本，不下载节目；
  /// 每个频道 30 分钟最多查一次，同时最多 4 个。
  func checkAvailability(_ sources: [Source]) async {
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-uiTest") { return }
    #endif
    let now = Date()
    let due = Array(sources.map(effective).filter {
      TVDirectoryCatalog.isTV($0) && TVAvailability.blocked($0) == nil
        && now.timeIntervalSince(probedAt[$0.id] ?? .distantPast) > 1800
    }.prefix(40))
    for source in due { probedAt[source.id] = now }
    var next = due.makeIterator()
    await withTaskGroup(of: (Source, [PlaybackDiagnosis]).self) { group in
      func enqueue() {
        guard let source = next.next() else { return }
        group.addTask {
          var results = [PlaybackDiagnosis]()
          for url in source.lines.prefix(5) {
            let result = await ManifestDiagnosticProbe.inspect(url, timeout: 6)
            results.append(result)
            if TVAvailability.probeReason([result]) == nil { break }
          }
          return (source, results)
        }
      }
      for _ in 0..<4 { enqueue() }
      while let (source, results) = await group.next() {
        if Task.isCancelled {
          probedAt[source.id] = nil
          continue
        }
        if let reason = TVAvailability.probeReason(results) {
          if unavailability(source) == nil { setUnavailable(source, reason, fromProbe: true) }
        } else if unavailable[TVDirectoryCatalog.identity(source)]?.fromProbe == true, results.last?.isPositive == true {
          setUnavailable(source, nil, fromProbe: true)
        }
        enqueue()
      }
      for source in due where Task.isCancelled { probedAt[source.id] = nil }
    }
  }

  private func beginLine(_ url: URL) -> UUID {
    let report = LineDiagnosis(line: index + 1, host: url.host ?? "本地来源", result: .connecting)
    lineDiagnostics.append(report)
    if lineDiagnostics.count > 24 { lineDiagnostics.removeFirst(lineDiagnostics.count - 24) }
    return report.id
  }

  private func updateLine(_ id: UUID, _ evidence: PlaybackDiagnosis, frame: Bool? = nil) {
    guard let index = lineDiagnostics.firstIndex(where: { $0.id == id }) else { return }
    lineDiagnostics[index].result = evidence
    if let frame { lineDiagnostics[index].observedFrame = frame }
  }

  func updateDisplayReadiness(_ ready: Bool) {
    guard displayReady != ready else { return }
    displayReady = ready
    if ready && !lineDiagnostics.isEmpty {
      lineDiagnostics[lineDiagnostics.count - 1].displayReady = true
    }
  }

  private func recordFrameDimensions(_ id: UUID, _ pixel: CVPixelBuffer) {
    guard let index = lineDiagnostics.firstIndex(where: { $0.id == id }) else { return }
    lineDiagnostics[index].dimensions = "\(CVPixelBufferGetWidth(pixel))x\(CVPixelBufferGetHeight(pixel))"
  }

  func inspectManifests() {
    guard let source = current, !probingManifests else { return }
    let candidates = Array((lines.isEmpty ? source.lines : lines).prefix(5).enumerated())
    guard !candidates.isEmpty else { return }
    manifestTask?.cancel()
    manifestDiagnostics = []
    probingManifests = true
    manifestTask = Task {
      defer {
        if !Task.isCancelled && current?.id == source.id { probingManifests = false }
      }
      await withTaskGroup(of: LineDiagnosis.self) { group in
        for (offset, url) in candidates {
          group.addTask {
            LineDiagnosis(line: offset + 1, host: url.host ?? "未知来源",
              result: await ManifestDiagnosticProbe.inspect(url))
          }
        }
        for await report in group {
          guard !Task.isCancelled, current?.id == source.id else {
            group.cancelAll()
            continue
          }
          manifestDiagnostics.append(report)
          manifestDiagnostics.sort { $0.line < $1.line }
        }
      }
    }
  }

  #if DEBUG
    func endAuditSample() {
      session?.cancel()
      player.replaceCurrentItem(with: nil)
    }
  #endif

  private func watch(_ url: URL, source: Source, replay: Bool) async throws -> Bool {
    let isHuya = source.id.hasPrefix("https://www.huya.com/")
    if isHuya && !replay && url.host?.hasSuffix(".huya.com") == true {
      let playlist = HuyaPlaylist(room: source, url: url, quality: selected)
      let played = try await monitor(
        AVPlayerItem(asset: playlist.asset), url, source: source, isHuya: true)
      withExtendedLifetime(playlist) {}
      if played { return true }
    }
    return try await monitor(AVPlayerItem(url: url), url, source: source, isHuya: isHuya)
  }

  private func monitor(_ item: AVPlayerItem, _ url: URL, source: Source, isHuya: Bool) async throws
    -> Bool
  {
    try Task.checkCancellation()
    displayReady = false
    let reportID = beginLine(url)
    if isHuya { item.preferredForwardBufferDuration = 5 }
    let requiresTVPicture = TVDirectoryCatalog.isTV(source)
    var videoEvidence = VideoStartupEvidence()
    // An audio clock alone must not mark a Huya video session as successful.
    var startupProbe: AVPlayerItemVideoOutput? =
      isHuya ? AVPlayerItemVideoOutput(pixelBufferAttributes: nil) : nil
    if let startupProbe { item.add(startupProbe) }
    // Unlike a running playback clock, output of a decoded pixel buffer is
    // positive evidence that the video path is functioning at that instant.
    var frameProbe: AVPlayerItemVideoOutput? =
      source.isTelevision && !isHuya ? AVPlayerItemVideoOutput(pixelBufferAttributes: nil) : nil
    if let frameProbe { item.add(frameProbe) }
    var observedFrame = false
    var recordedTV = false
    var outcome: PlaybackDiagnosis?
    var health: VideoHealth? = requiresTVPicture ? VideoHealth() : nil
    if let health { item.add(health.output) }
    // A live HLS item can remain readyToPlay after AVFoundation ends it.
    // An explicit user pause does not send either end notification.
    var ended = false
    var failedEnd = false
    var endError: Error?
    let endWatcher = Task {
      for await _ in NotificationCenter.default.notifications(
        named: AVPlayerItem.didPlayToEndTimeNotification, object: item)
      {
        ended = true
        break
      }
    }
    let errorWatcher = Task {
      for await note in NotificationCenter.default.notifications(
        named: AVPlayerItem.failedToPlayToEndTimeNotification, object: item)
      {
        failedEnd = true
        endError = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        break
      }
    }
    defer {
      endWatcher.cancel()
      errorWatcher.cancel()
    }
    player.replaceCurrentItem(with: item)
    player.play()
    var fps: Float = 0
    let inspect = Task {
      if let track = try? await item.asset.loadTracks(withMediaType: .video).first,
        let rate = try? await track.load(.nominalFrameRate), rate.isFinite
      {
        fps = rate
      }
    }
    defer { inspect.cancel() }
    var previous = Double.nan
    var stalled = 0
    var started = false
    var waitingSince: Date?
    while stalled < (started ? (isHuya ? 14 : 25) : 40) {
      try await Task.sleep(for: .milliseconds(400))
      try Task.checkCancellation()
      if let event = item.accessLog()?.events.last {
        let size = item.presentationSize
        let bitrate = event.indicatedBitrate
        let rate = bitrate.isFinite && bitrate > 0 ? "   \(Int(bitrate/1000)) kb/s" : ""
        let average = event.averageVideoBitrate
        var stats = ["\(Int(size.width)) × \(Int(size.height))" + rate]
        if fps > 0 { stats.append(String(format: "帧率 %.1f fps", fps)) }
        if average.isFinite && average > 0 { stats.append("码率 \(Int(average/1000)) kb/s") }
        let position = item.currentTime()
        if let range = item.loadedTimeRanges.map({ $0.timeRangeValue }).first(where: {
          $0.containsTime(position)
        }) {
          let buffered = range.end.seconds - position.seconds
          if buffered.isFinite { stats.append(String(format: "缓冲 %.1f 秒", buffered)) }
        }
        stats.append("丢帧 \(event.numberOfDroppedVideoFrames)   卡顿 \(event.numberOfStalls)")
        stats.append("线路 \(index + 1) / \(lines.count)")
        let text = stats.joined(separator: "\n")
        if details != text { details = text }
      }
      if item.status == .failed || failedEnd {
        let status = item.errorLog()?.events.last(where: { (400...599).contains($0.errorStatusCode) })?.errorStatusCode
        outcome = PlaybackDiagnosis.classify(error: item.error ?? endError, httpStatus: status)
        break
      }
      if ended && (isHuya || (source.isTelevision && item.duration.isIndefinite)) {
        outcome = .ended
        break
      }
      if isHuya && started && player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
        if let since = waitingSince, Date().timeIntervalSince(since) > 5 {
          outcome = .stalled
          break
        }
        if waitingSince == nil { waitingSince = Date() }
      } else {
        waitingSince = nil
      }
      if started && item.duration.isIndefinite && player.timeControlStatus == .paused
        && item.error != nil
      {
        break
      }
      let position = item.currentTime()
      if let probe = startupProbe {
        if probe.hasNewPixelBuffer(forItemTime: position),
          probe.copyPixelBuffer(forItemTime: position, itemTimeForDisplay: nil) != nil
        {
          item.remove(probe)
          startupProbe = nil
          observedFrame = true
          updateLine(reportID, .videoDecoded, frame: true)
        } else {
          stalled += 1
          continue
        }
      }
      if let probe = frameProbe, probe.hasNewPixelBuffer(forItemTime: position),
        let pixel = probe.copyPixelBuffer(forItemTime: position, itemTimeForDisplay: nil) {
        observedFrame = true
        recordFrameDimensions(reportID, pixel)
        updateLine(reportID, .videoDecoded, frame: true)
        item.remove(probe)
        frameProbe = nil
      }
      if health?.looksCorrupted(position) == true {
        outcome = .corrupt
        break
      }
      if let probe = health, probe.finished {
        item.remove(probe.output)
        health = nil
      }
      if observedFrame && !recordedTV && health == nil && requiresTVPicture {
        // Only an inspected picture can enter the TV history. A deleted
        // custom source is excluded by the local history model.
        TVViewingHistory.record(source, store: defaults)
        setUnavailable(source, nil, fromProbe: false)
        recordedTV = true
      }
      let time = position.seconds
      if time.isFinite && time > 0
        && (!previous.isFinite || time - previous >= 0.1 || previous - time > 1)
      {
        videoEvidence.observe(frame: observedFrame, advancing: !isPaused, interval: 0.4)
        if requiresTVPicture && !videoEvidence.ready {
          // A playing audio clock is not a usable TV picture. Keep the
          // connecting state and try the next available source line if needed.
          if videoEvidence.advancingWithoutFrame <= 0.5 { updateLine(reportID, .clockAdvanced) }
          if videoEvidence.missingVideo {
            outcome = .videoMissing
            break
          }
          previous = time
          stalled = 0
          continue
        }
        if !started {
          started = true
          if !observedFrame { updateLine(reportID, .clockAdvanced) }
          defaults.set(try? JSONEncoder().encode(source), forKey: "last")
          message = ""
          syncPresence()
        }
        stalled = 0
        previous = time
      } else if started && player.timeControlStatus == .paused {
        // Keep system pause and end-of-file under the viewer's control.
        continue
      } else {
        stalled += 1
      }
    }
    let status = started && item.error == nil && endError == nil ? nil
      : item.errorLog()?.events.last(where: { (400...599).contains($0.errorStatusCode) })?.errorStatusCode
    let finalOutcome = outcome ?? PlaybackDiagnosis.classify(
      error: item.error ?? endError, httpStatus: status, fallback: started ? .stalled : .timeout)
    updateLine(reportID, finalOutcome, frame: observedFrame)
    player.replaceCurrentItem(with: nil)
    return started && (!requiresTVPicture || (finalOutcome != .videoMissing && finalOutcome != .corrupt))
  }
}

final class PlayerLayerView: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
  var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct Video: UIViewRepresentable {
  let player: AVPlayer
  var fillScreen = false
  var onReadyChanged: (Bool) -> Void = { _ in }

  func makeCoordinator() -> Coordinator { Coordinator(onReadyChanged: onReadyChanged) }

  func makeUIView(context: Context) -> PlayerLayerView {
    let view = PlayerLayerView()
    view.backgroundColor = .black
    view.playerLayer.videoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
    view.playerLayer.player = player
    context.coordinator.attach(to: view.playerLayer)
    return view
  }

  func updateUIView(_ view: PlayerLayerView, context: Context) {
    if view.playerLayer.player !== player {
      view.playerLayer.player = player
    }
    let gravity: AVLayerVideoGravity = fillScreen ? .resizeAspectFill : .resizeAspect
    if view.playerLayer.videoGravity != gravity {
      view.playerLayer.videoGravity = gravity
    }
  }

  static func dismantleUIView(_ view: PlayerLayerView, coordinator: Coordinator) {
    coordinator.detach()
  }

  final class Coordinator: NSObject, AVPictureInPictureControllerDelegate {
    private var pip: AVPictureInPictureController?
    private var activeObserver: NSObjectProtocol?
    private var readyObservation: NSKeyValueObservation?
    private let onReadyChanged: (Bool) -> Void
    init(onReadyChanged: @escaping (Bool) -> Void) { self.onReadyChanged = onReadyChanged }

    func attach(to layer: AVPlayerLayer) {
      readyObservation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
        let ready = layer.isReadyForDisplay
        DispatchQueue.main.async { self?.onReadyChanged(ready) }
      }
      guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
      if let controller = AVPictureInPictureController(playerLayer: layer) {
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pip = controller
      }
      activeObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        guard let pip = self?.pip, pip.isPictureInPictureActive else { return }
        pip.stopPictureInPicture()
      }
    }

    func detach() {
      readyObservation?.invalidate()
      readyObservation = nil
      if let activeObserver {
        NotificationCenter.default.removeObserver(activeObserver)
        self.activeObserver = nil
      }
      pip?.delegate = nil
      pip = nil
    }

    func pictureInPictureController(
      _ pictureInPictureController: AVPictureInPictureController,
      restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler:
        @escaping (Bool) -> Void
    ) {
      completionHandler(true)
    }
  }
}
