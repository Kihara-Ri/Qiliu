import AVKit
import SwiftUI

@MainActor
final class Playback: ObservableObject {
  let player = AVPlayer()
  let compatibilityDriver = NativeVLCDriver()
  @Published private(set) var activeEngine = TVPlaybackEngine.native
  var compatibilityAvailable: Bool { NativeVLCDriver.available }
  @Published private(set) var current: Source?
  @Published private(set) var message = ""
  @Published private(set) var failed = false
  @Published private(set) var lines = [URL]()
  @Published private(set) var lineQualityIDs = [String]()
  @Published private(set) var lineDiagnostics = [LineDiagnosis]()
  @Published private(set) var manifestDiagnostics = [LineDiagnosis]()
  @Published private(set) var resolutionDiagnostic: PlaybackDiagnosis?
  @Published private(set) var probingManifests = false
  @Published private(set) var displayReady = false
  @Published private(set) var videoLayerRevision = 0
  @Published var diagnosticsOpen = false
  @Published private(set) var index = 0
  @Published var isPaused = false
  @Published private(set) var favorites: [Source]
  @Published var muted: Bool {
    didSet {
      player.isMuted = muted
      compatibilityDriver.setVolume(volume, muted: muted)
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
  @Published var volume: Float {
    didSet {
      player.volume = volume
      compatibilityDriver.setVolume(volume, muted: muted)
      defaults.set(volume, forKey: "volume")
    }
  }
  @Published var resume: Bool { didSet { defaults.set(resume, forKey: "resume") } }
  private let defaults: UserDefaults
  private var session: Task<Void, Never>?
  private var manifestTask: Task<Void, Never>?
  private let routeManager = TVManagedRouteResolver()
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
      if args.contains("-uiTest"), args.contains("-officialNewsAudit") || args.contains("-officialCCTV1Audit") {
        player.isMuted = true
        Task { await self.officialTVAudit(channel: args.contains("-officialCCTV1Audit") ? 0 : 1) }
        return
      }
      if args.contains("-uiTest"), args.contains("-syntheticTVFixture") {
        // Only explicitly staged self-generated local files. Do not hit any live source.
        Task { await self.syntheticTVTest() }
        return
      }
      if PickerFixture.enabled {
        favorites = PickerFixture.streamers + [Source.tv[0]]
        statuses = PickerFixture.statuses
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
      current = Source.tv[0]
      failed = true
      message = "未观察到视频画面"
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
    if resume, let data = store.data(forKey: "last"),
      let last = try? JSONDecoder().decode(Source.self, from: data)
    {
      play(last)
    }
  }

  func toggle(_ source: Source) {
    if let i = favorites.firstIndex(where: { $0.id == source.id }) {
      favorites.remove(at: i)
    } else {
      favorites.insert(source, at: 0)
    }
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
    if activeEngine == .compatibility, compatibilityDriver.activeID != nil {
      compatibilityDriver.setPaused(paused)
      isPaused = paused
      syncPresence()
      return
    }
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
      status = "连接失败"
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

  func switchPlaybackEngine() {
    guard compatibilityAvailable, let source = current, TVDirectoryCatalog.isTV(source) else { return }
    let prefer = activeEngine != .compatibility
    if lineQualityIDs.indices.contains(index) {
      play(source, quality: lineQualityIDs[index], preferCompatibility: prefer)
    } else {
      play(source, start: index, preferCompatibility: prefer)
    }
  }

  func play(_ requestedSource: Source, start: Int = 0, quality: String? = nil,
    preferCompatibility: Bool? = nil) {
    // Reuse a custom channel's current metadata, not an old URL from a
    // previously saved history or resume entry. Never revive a deleted source.
    guard let resolvedSource = TVCustomSources.resolve(requestedSource, store: defaults) else {
      if current == nil { defaults.removeObject(forKey: "last") }
      notice = "此自定义频道已删除"
      return
    }
    let source = TVPublicSources.preferred(resolvedSource)
    let wanted = quality ?? (source.id == current?.id ? selected : "")
    let useCompatibility = compatibilityAvailable && TVDirectoryCatalog.isTV(source)
      && TVEngineFallbackPolicy.prefersCompatibility(explicit: preferCompatibility)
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
    isPaused = false
    session?.cancel()
    compatibilityDriver.stop()
    activeEngine = .native
    player.replaceCurrentItem(with: nil)
    current = source
    index = 0
    lines = []
    lineQualityIDs = []
    failed = false
    message = "正在连接…"
    syncPresence()
    session = Task {
      do {
        let isHuya = source.id.hasPrefix("https://www.huya.com/")
        let isCCTV = source.id.hasPrefix("https://tv.cctv.com/")
        var renewals = 0
        var first = start
        var lastRecovery = Date.distantPast
        var checkedCompatibility = Set<URL>()
        let preferCompatibleRoutes = useCompatibility
        let limit = isHuya ? 4 : isCCTV ? 0 : 1
        while renewals <= limit {
          try Task.checkCancellation()
          let catalogURL = URL(string: TVRouteCatalog.configuredAddress(store: defaults))
          let managed = TVManagedRouteResolver.supports(source)
          let resolved = try await routeManager.resolve(source, quality: wanted, catalogURL: catalogURL)
          try Task.checkCancellation()
          // Persist the room identity, never a short-lived CDN URL.
          let saved = resolved.source
          options = resolved.options
          selected = resolved.selected
          if resolved.replay { notice = "正在播放回放" }
          if !wanted.isEmpty && selected != wanted { notice = "该画质暂不可用，已使用平台返回的画质" }
          current = saved
          lines = resolved.lines
          lineQualityIDs = resolved.lineQualityIDs
          manifestDiagnostics = resolved.routeDiagnostics
          syncPresence()
          for offset in 0..<min(lines.count, managed ? TVRouteOrdering.maximumAttempts : 5) {
            try Task.checkCancellation()
            index = (first + offset) % lines.count
            if lineQualityIDs.indices.contains(index) {
              let nextQuality = lineQualityIDs[index]
              if selected != nextQuality { notice = "画面未正常加载，尝试其他可用线路" }
              selected = nextQuality
              message = "正在连接 " + (options.first(where: { $0.id == selected })?.label ?? "画质") + "…"
            } else {
              message = "正在连接线路 \(index + 1)…"
            }
            syncPresence()
            let route = lines[index]
            var progressed: Bool
            let permittedCompatibility: Bool
            if preferCompatibleRoutes {
              checkedCompatibility.insert(route)
              permittedCompatibility = await allowsCompatibility(route, source: saved)
            } else {
              permittedCompatibility = false
            }
            if permittedCompatibility {
              try Task.checkCancellation()
              progressed = try await watchCompatibility(route, source: saved)
            } else {
              if preferCompatibleRoutes { notice = "该线路未通过明文清单检查，保留原生播放器" }
              activeEngine = .native
              progressed = try await watch(route, source: saved, replay: resolved.replay)
              if !progressed, !checkedCompatibility.contains(route), compatibilityAvailable,
                TVDirectoryCatalog.isTV(saved),
                let failure = lineDiagnostics.last?.result,
                TVEngineFallbackPolicy.canAutomaticallyRetry(explicit: preferCompatibility, result: failure) {
                checkedCompatibility.insert(route)
                if await allowsCompatibility(route, source: saved) {
                  try Task.checkCancellation()
                  notice = "原生画面异常，使用兼容内核尝试同一线路"
                  progressed = try await watchCompatibility(route, source: saved)
                }
              }
            }
            if managed, let last = lineDiagnostics.last, !last.result.isPositive,
              last.result != .connecting {
              await routeManager.observe(route, state: .failed)
            }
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
        compatibilityDriver.stop()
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
        syncPresence()
      }
    }
  }

  private func beginLine(_ url: URL, engine: TVPlaybackEngine = .native) -> UUID {
    let report = LineDiagnosis(line: index + 1, host: url.host ?? "本地来源", result: .connecting,
      qualityLabel: qualityLabel(forLine: index), engineLabel: engine.label)
    lineDiagnostics.append(report)
    persistTVEvidence()
    if lineDiagnostics.count > 24 { lineDiagnostics.removeFirst(lineDiagnostics.count - 24) }
    return report.id
  }

  private func updateLine(_ id: UUID, _ evidence: PlaybackDiagnosis, frame: Bool? = nil) {
    guard let index = lineDiagnostics.firstIndex(where: { $0.id == id }) else { return }
    lineDiagnostics[index].result = evidence
    if let frame { lineDiagnostics[index].observedFrame = frame }
    persistTVEvidence()
  }

  func updateDisplayReadiness(_ ready: Bool) {
    guard activeEngine == .native, displayReady != ready else { return }
    displayReady = ready
    if ready && !lineDiagnostics.isEmpty {
      lineDiagnostics[lineDiagnostics.count - 1].displayReady = true
    }
    persistTVEvidence()
  }

  private func recordFrameDimensions(_ id: UUID, _ pixel: CVPixelBuffer) {
    guard let index = lineDiagnostics.firstIndex(where: { $0.id == id }) else { return }
    lineDiagnostics[index].dimensions = "\(CVPixelBufferGetWidth(pixel))x\(CVPixelBufferGetHeight(pixel))"
  }

  // Bounded, local evidence from the user's current CCTV session only.
  // No media bytes, URL paths, queries, credentials or other viewing history.
  private func persistTVEvidence() {
    #if DEBUG
    guard let source = current, TVDirectoryCatalog.isTV(source),
      source.title.uppercased().hasPrefix("CCTV") else { return }
    struct Report: Codable {
      let quality: String?
      let engine: String?
      let result: String
      let decoded: Bool
      let displayReady: Bool
      let dimensions: String?
    }
    struct Snapshot: Codable {
      let date: Date
      let channel: String
      let lines: [Report]
    }
    let value = Snapshot(date: Date(), channel: source.title, lines: lineDiagnostics.suffix(12).map {
      Report(quality: $0.qualityLabel, engine: $0.engineLabel, result: $0.result.title, decoded: $0.observedFrame, displayReady: $0.displayReady, dimensions: $0.dimensions)
    })
    if let data = try? JSONEncoder().encode(value) {
      try? data.write(to: URL.documentsDirectory.appending(path: "cctv-diagnostic.json"), options: .atomic)
    }
    #endif
  }

  func qualityLabel(forLine index: Int) -> String? {
    guard lineQualityIDs.indices.contains(index) else { return nil }
    return options.first(where: { $0.id == lineQualityIDs[index] })?.label
  }

  func inspectManifests() {
    guard let source = current, !probingManifests else { return }
    let candidates = Array((lines.isEmpty ? source.lines : lines).prefix(5).enumerated()).map {
      ($0.offset, $0.element, qualityLabel(forLine: $0.offset))
    }
    guard !candidates.isEmpty else { return }
    manifestTask?.cancel()
    manifestDiagnostics = []
    probingManifests = true
    manifestTask = Task {
      defer {
        if !Task.isCancelled && current?.id == source.id { probingManifests = false }
      }
      await withTaskGroup(of: LineDiagnosis.self) { group in
        for (offset, url, label) in candidates {
          group.addTask {
            LineDiagnosis(line: offset + 1, host: url.host ?? "未知来源",
              result: await ManifestDiagnosticProbe.inspect(url), qualityLabel: label)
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
    func syntheticTVTest() async {
      let wantsVLC = ProcessInfo.processInfo.arguments.contains("-compatibility")
      let out = URL.documentsDirectory.appending(path: wantsVLC ? "synthetic-vlc-result.txt" : "synthetic-tv-result.txt")
      var results: [String] = []
      let args = ProcessInfo.processInfo.arguments
      let localHLS = args.contains("-localHLSFixture")
      let names = localHLS ? ["synthetic-hls.m3u8"]
        : ["synthetic-h264.mp4", "synthetic-hevc.mp4", "synthetic-audio.m4a"]
          + (wantsVLC ? ["synthetic-gray.mp4", "synthetic-gray-blocks.mp4"] : [])
      for name in names {
        let path = localHLS ? URL(string: "http://127.0.0.1:18752/synthetic-hls.m3u8")!
          : URL.documentsDirectory.appending(path: name)
        guard localHLS || FileManager.default.fileExists(atPath: path.path) else { results.append(name + " missing"); continue }
        let source = Source(title: "务实测试 " + name, id: "iptv:QiliuSynthetic.jp", lines: [path], country: "JP")
        play(source, preferCompatibility: wantsVLC)
        var firstMediaTime: Double?
        var firstFrameCount = 0
        var latestMediaTime = 0.0
        var latestFrameCount = 0
        var evidenceStart: Date?
        var samples = [String]()
        var verified = false
        for _ in 0..<65 {
          try? await Task.sleep(for: .milliseconds(400))
          let report = lineDiagnostics.last
          if name.contains("audio") || name.contains("gray") {
            if report?.result == .videoMissing || report?.result == .grayVideo { break }
          } else if report?.observedFrame == true && displayReady {
            let sample = compatibilityDriver.activeID.flatMap { compatibilityDriver.report($0) }
            let seconds = sample?.seconds ?? player.currentTime().seconds
            if seconds.isFinite {
              if firstMediaTime == nil {
                firstMediaTime = seconds
                firstFrameCount = sample?.displayed ?? 0
                evidenceStart = Date()
              }
              latestMediaTime = seconds
              latestFrameCount = sample?.displayed ?? 0
              if samples.count < 65 { samples.append("\(String(format: "%.1f", seconds))/\(latestFrameCount)") }
              let mediaElapsed = seconds - (firstMediaTime ?? seconds)
              let wallElapsed = Date().timeIntervalSince(evidenceStart ?? Date())
              if mediaElapsed >= 8 && mediaElapsed / max(wallElapsed, 0.1) >= 0.8
                && (sample == nil || latestFrameCount-firstFrameCount >= 100) {
                verified = true
                break
              }
            }
          }
          if failed { break }
        }
        let report = lineDiagnostics.last
        results.append("\(name) engine=\(report?.engineLabel ?? "-") decoded=\(report?.observedFrame ?? false) display=\(report?.displayReady ?? false) dimensions=\(report?.dimensions ?? "-") result=\(report?.result.title ?? message) verified=\(verified) mediaSeconds=\(String(format: "%.2f", latestMediaTime-(firstMediaTime ?? latestMediaTime))) displayedDelta=\(latestFrameCount-firstFrameCount) samples=\(samples.joined(separator: ","))")
        try? results.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
        endAuditSample()
      }
      results.append("DONE")
      try? results.joined(separator: "\n").write(to: out, atomically: true, encoding: .utf8)
    }

    func endAuditSample() {
      session?.cancel()
      compatibilityDriver.stop()
      player.replaceCurrentItem(with: nil)
    }
  #endif

  /// For existing authorized HTTPS HLS URLs only. Check the public manifest
  /// text and any distinct listed master; never request keys or licenses.
  private func allowsCompatibility(_ url: URL, source: Source) async -> Bool {
    guard compatibilityAvailable, TVDirectoryCatalog.isTV(source) else { return false }
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-syntheticTVFixture") {
      if url.isFileURL { return true }
      // Only the exact loopback fixture in an explicitly launched debug test.
      if ProcessInfo.processInfo.arguments.contains("-localHLSFixture"),
        url.absoluteString == "http://127.0.0.1:18752/synthetic-hls.m3u8" { return true }
    }
    #endif
    let result = await ManifestDiagnosticProbe.inspect(url)
    guard TVEngineFallbackPolicy.manifestAllowsCompatibility(result) else { return false }
    if source.lines.count == 1, let master = source.lines.first, master != url, master.host == url.host {
      let masterResult = await ManifestDiagnosticProbe.inspect(master)
      guard TVEngineFallbackPolicy.manifestAllowsCompatibility(masterResult) else { return false }
    }
    return !Task.isCancelled
  }

  private func watchCompatibility(_ url: URL, source: Source) async throws -> Bool {
    try Task.checkCancellation()
    player.replaceCurrentItem(with: nil)
    activeEngine = .compatibility
    displayReady = false
    let id = beginLine(url, engine: .compatibility)
    message = "正在使用兼容内核…"
    syncPresence()
    // Give SwiftUI a frame to install the retained native render surface.
    try await Task.sleep(for: .milliseconds(200))
    try Task.checkCancellation()
    guard let token = compatibilityDriver.start(url, volume: volume, muted: muted) else {
      updateLine(id, .unavailable("兼容内核未成功启动。"))
      return false
    }
    defer { compatibilityDriver.stop(token) }
    var evidence = TVCompatibilityEvidence()
    var grayEvidence = TVGrayFrameEvidence()
    let checkGray = source.title.uppercased().hasPrefix("CCTV") || url.isFileURL
    var started = false
    var previous = -1.0
    var waiting = 0.0
    var startupElapsed = 0.0
    var outcome: PlaybackDiagnosis = .timeout
    while waiting < (started ? 24 : 18) {
      try await Task.sleep(for: .milliseconds(400))
      try Task.checkCancellation()
      guard let data = compatibilityDriver.report(token) else { break }
      if isPaused { continue }
      if !started {
        startupElapsed += 0.4
        if startupElapsed >= 22 { outcome = evidence.observedPicture ? .displayMissing : .timeout; break }
      }
      if data.failed { outcome = .unknown("VLC 报告播放失败，未确认具体网络或编码原因。"); break }
      if data.ended { outcome = .ended; break }
      let advancing = data.seconds > previous + 0.1
      evidence.observe(decoded: data.decoded, displayed: data.displayed, hasOutput: data.hasOutput,
        advancing: advancing, interval: 0.4)
      if evidence.observedPicture && checkGray && !started {
        if let tone = compatibilityDriver.frameTone(token, advancing: advancing) {
          grayEvidence.observe(tone, at: data.seconds)
        }
        if grayEvidence.persistentGray { outcome = .grayVideo; break }
      }
      // Do not certify a gray or unverified frame. Stop snapshot sampling after
      // startup validation; continued playback uses presentation counters.
      let pictureCheckReady = !checkGray || grayEvidence.stableNormal
      if evidence.observedPicture && pictureCheckReady && !started {
        if let i = lineDiagnostics.firstIndex(where: { $0.id == id }) {
          lineDiagnostics[i].dimensions = "\(Int(data.size.width))x\(Int(data.size.height))"
          lineDiagnostics[i].displayReady = true
        }
        displayReady = true
        updateLine(id, .videoDecoded, frame: true)
        if !checkGray || grayEvidence.stableNormal { TVViewingHistory.record(source, store: defaults) }
        if TVManagedRouteResolver.supports(source), (!checkGray || grayEvidence.stableNormal) {
          await routeManager.observe(url, state: .picture)
        }
        defaults.set(try? JSONEncoder().encode(source), forKey: "last")
        message = ""
        notice = "兼容内核 · 已检测到视频输出（暂不支持画中画）"
        started = true
        syncPresence()
      }
      if evidence.missingPicture { outcome = .videoMissing; break }
      if !started && advancing && evidence.advancingWithoutPicture < 0.5 {
        updateLine(id, .clockAdvanced)
      }
      if advancing { previous = data.seconds; waiting = 0 }
      else { waiting += 0.4 }
      details = "\(Int(data.size.width)) × \(Int(data.size.height))\nVLC 解码 \(data.decoded) · 显示 \(data.displayed) 帧\n线路 \(index + 1) / \(lines.count)"
      if started { outcome = .stalled }
    }
    updateLine(id, outcome, frame: evidence.observedPicture)
    return started && outcome != .grayVideo && outcome != .videoMissing
  }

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
    let isCCTV = source.id.hasPrefix("https://tv.cctv.com/")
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
    var renderWait = 0.0
    var layerRebuilt = false
    var outcome: PlaybackDiagnosis?
    var health: VideoHealth? = source.id.hasPrefix("https://tv.cctv.com/") ? VideoHealth() : nil
    var recordedRoutePicture = false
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
      if observedFrame && !recordedTV && TVDirectoryCatalog.isTV(source) && !isCCTV {
        // Only an observed video frame can enter the TV history. A deleted
        // custom source is excluded by the local history model.
        TVViewingHistory.record(source, store: defaults)
        recordedTV = true
      }
      if health?.looksCorrupted(position) == true {
        outcome = .corrupt
        break
      }
      if health?.persistentBlack == true {
        outcome = .blackVideo
        break
      }
      if let probe = health, probe.finished {
        if probe.validPicture && displayReady && observedFrame && !recordedRoutePicture {
          await routeManager.observe(url, state: .picture)
          recordedRoutePicture = true
          TVViewingHistory.record(source, store: defaults)
        }
        item.remove(probe.output)
        health = nil
      }
      if !isCCTV && TVManagedRouteResolver.supports(source) && observedFrame && displayReady && !recordedRoutePicture {
        await routeManager.observe(url, state: .picture)
        recordedRoutePicture = true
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
        if isCCTV && observedFrame && !displayReady && !isPaused && UIApplication.shared.applicationState == .active {
          renderWait += 0.4
          if renderWait >= 5 && !layerRebuilt {
            layerRebuilt = true
            videoLayerRevision += 1
            renderWait = 0
          } else if renderWait >= 8 && layerRebuilt {
            outcome = .displayMissing
            break
          }
        } else { renderWait = 0 }
        if !started {
          started = true
          if !observedFrame { updateLine(reportID, .clockAdvanced) }
          if isCCTV, observedFrame, notice == "画面未正常加载，尝试其他可用线路" {
            notice = "已检测到视频帧 · " + (options.first(where: { $0.id == selected })?.label ?? "当前画质")
          }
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
    return started && (!requiresTVPicture || !TVEngineFallbackPolicy.canRetry(finalOutcome))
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
