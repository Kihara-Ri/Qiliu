import SwiftUI

/// 根视图：持有界面状态，按设备与方向选择布局，处理键盘快捷键、空闲淡出和前后台切换。
/// - 竖屏 iPhone：Viewer+Portrait.swift
/// - iPhone 横屏与 iPad：Viewer+Cinema.swift
/// 具体控件在 Components/ 下，各自一个文件。
struct Viewer: View {
  @EnvironmentObject var model: Playback
  @EnvironmentObject var liveAlerts: LiveNotificationMonitor
  @Environment(\.accessibilityReduceMotion) var reduced
  @Environment(\.scenePhase) var scenePhase
  @State var listOpen = false
  @State var settingsOpen = false
  @State var settingsTab: SettingsTab = .general
  @State var statsOpen = false
  @State var danmakuOpen = false
  @StateObject var danmaku = DanmakuFeed()
  @AppStorage("danmaku") var danmakuEnabled = true
  @State var fillScreen = false
  @State var scaleToast = ""
  @State var scaleToastSeq = 0
  @AppStorage("ice") var ice = false
  @AppStorage("gearX") var gearX = 1.0
  @AppStorage("gearY") var gearY = 0.0
  @State var moving = false
  var palette: QiliuPalette { QiliuPalette(ice: ice) }
  @AppStorage("panelAlpha") var panelAlpha = 0.9
  @AppStorage("gearAlpha") var gearAlpha = 1.0
  @AppStorage("idleAlpha") var idleAlpha = 0.25
  @State var idle = false
  @State var activity = 0
  @State var showLogin = false
  @State var account = ""
  @State var accountAvatar: URL?
  @State var listTab = 0
  @State var input = ""
  @State var error = ""
  @State var anchorHits = [AnchorHit]()
  @State var anchorFailures = [String]()
  @State var anchorRetry = 0
  @State var searchingAnchors = false
  /// 电视目录与筛选放在根视图，旋转切换布局时不重新加载。
  @State var channels = [Source]()
  @State var filters = ChannelFilters()
  @State var tvPage = TVDirectoryPage.home
  /// 竖屏上拉展开的进度；画面层和布局都按它取值。
  @State var collapse = PlayerCollapse()
  @Environment(\.accessibilityVoiceOverEnabled) var voiceOver
  @FocusState var editing: Bool

  func revealList(_ visible: Bool) {
    editing = false
    withAnimation(reduced ? nil : .smooth(duration: 0.34)) {
      listOpen = visible
      if visible {
        settingsOpen = false
        danmakuOpen = false
      }
    }
  }

  func revealSettings(_ visible: Bool) {
    editing = false
    withAnimation(reduced ? nil : .smooth(duration: 0.28)) {
      settingsOpen = visible
      if visible { listOpen = false }
    }
  }

  func restorePlayer() {
    withAnimation(CollapseDrag.animation(reduced: reduced)) { collapse.set(collapsed: false) }
  }

  /// 可以收弹幕的直播间：开关打开、平台支持、直播没有失败。
  private var danmakuSource: Source? {
    guard danmakuEnabled, !model.failed, let current = model.current, DanmakuRoom.kind(of: current) != nil
    else { return nil }
    return current
  }

  /// 起播成功后开始收；重连期间继续收，换直播间或失败时丢掉记录。
  func syncDanmaku() {
    let source = danmakuSource
    if source == nil || model.message.isEmpty {
      danmaku.watch(source)
    } else if source?.id != danmaku.room {
      danmaku.watch(nil)
    }
    if danmaku.room == nil { danmakuOpen = false }
  }

  func toggleDanmaku() {
    guard danmaku.room != nil else { return }
    wakeHud()
    let open = !danmakuOpen
    if open {
      revealList(false)
      restorePlayer()
    }
    withAnimation(reduced ? nil : .smooth(duration: 0.28)) { danmakuOpen = open }
  }

  func wakeHud() {
    activity += 1
  }

  var body: some View {
    GeometryReader { geo in
      let isPad = UIDevice.current.userInterfaceIdiom == .pad
      let phonePortrait = !isPad && geo.size.height > geo.size.width

      let playerCollapse = phonePortrait && model.current != nil ? collapse : PlayerCollapse()

      ZStack(alignment: .top) {
        Color.black.ignoresSafeArea()

        if playerCollapse.progress > 0 {
          // 迷你条底色垫在画面层下面，缩小后的画面才不会被盖住。
          palette.panel
            .frame(height: playerCollapse.stageHeight(full: geo.size.width * 9 / 16))
            .opacity(Double(playerCollapse.progress))
        }

        // Single persistent video layer across portrait/landscape — zero black flash or PiP teardown on rotation.
        if model.current != nil {
          Video(player: model.player, fillScreen: !phonePortrait && fillScreen, onReadyChanged: model.updateDisplayReadiness)
            .frame(
              width: phonePortrait ? geo.size.width : nil,
              height: phonePortrait ? geo.size.width * 9 / 16 : nil
            )
            .frame(
              maxWidth: phonePortrait ? nil : .infinity,
              maxHeight: phonePortrait ? nil : .infinity
            )
            .ignoresSafeArea(edges: phonePortrait ? [] : .all)
            .clipped()
            .scaleEffect(playerCollapse.videoScale(width: geo.size.width), anchor: .topLeading)
            .offset(playerCollapse.videoOffset)
            .accessibilityHidden(listOpen || settingsOpen)
        }

        if phonePortrait {
          phonePortraitLayout(geo: geo)
            .statusBarHidden(false)
        } else {
          cinemaLayout(geo: geo, isPad: isPad)
            .statusBarHidden(model.current != nil && idle && !listOpen && !settingsOpen)
        }

        if !scaleToast.isEmpty && !phonePortrait {
          Text(scaleToast)
            .font(.footnote.weight(.medium))
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(palette.line, lineWidth: 1))
            .padding(.top, 22)
            .transition(.opacity)
            .allowsHitTesting(false)
            .zIndex(9)
        }

        // iPad keeps the 2-column centered glass settings modal; iPhone uses native iOS sheet below.
        if settingsOpen && isPad {
          ZStack(alignment: .center) {
            Color.black.opacity(0.56)
              .ignoresSafeArea()
              .onTapGesture { revealSettings(false) }
            PadSettingsModal(
              size: geo.size, selection: $settingsTab, account: $account, avatar: $accountAvatar,
              onLogin: { showLogin = true },
              onClose: { revealSettings(false) },
              onAdjustPosition: {
                moving = true
                revealSettings(false)
              })
          }
          .transition(.opacity)
          .zIndex(10)
        }
      }
      .sheet(
        isPresented: Binding(
          get: { settingsOpen && !isPad },
          set: { if !$0 { settingsOpen = false } }
        )
      ) {
        PhoneSettingsSheet(
          account: $account, avatar: $accountAvatar, showLogin: $showLogin,
          onDone: { settingsOpen = false }
        )
        .preferredColorScheme(.dark)
      }
      .sheet(isPresented: $model.diagnosticsOpen) {
        PlaybackDiagnosticsSheet()
          .preferredColorScheme(.dark)
          .environment(\.qiliuPalette, palette)
      }
      .background {
        if !editing {
          Group {
            Button("播放或暂停") { togglePlayPause() }
              .keyboardShortcut(.space, modifiers: [])
            Button("静音切换") { model.muted.toggle() }
              .keyboardShortcut("m", modifiers: [])
            Button("输入链接") {
              if !phonePortrait { revealList(true) }
              editing = true
            }.keyboardShortcut("l", modifiers: .command)
            Button("弹幕记录") { toggleDanmaku() }
              .keyboardShortcut("c", modifiers: [])
            Button("收起") {
              if settingsOpen {
                revealSettings(false)
              } else if danmakuOpen {
                toggleDanmaku()
              } else if listOpen {
                revealList(false)
              }
            }.keyboardShortcut(.escape, modifiers: [])
            Button("调高") { model.volume = min(1, model.volume + 0.05) }
              .keyboardShortcut(.upArrow, modifiers: [])
            Button("调低") { model.volume = max(0, model.volume - 0.05) }
              .keyboardShortcut(.downArrow, modifiers: [])
          }.frame(width: 0, height: 0).clipped().opacity(0).accessibilityHidden(true)
        }
      }
      .overlay(alignment: .bottom) { RemovedFavoriteToast() }
      .onChange(of: model.current?.id) { _, _ in syncDanmaku() }
      .onChange(of: model.message) { _, _ in syncDanmaku() }
      .onChange(of: model.failed) { _, _ in syncDanmaku() }
      .onChange(of: danmakuEnabled) { _, _ in syncDanmaku() }
      .onAppear { syncDanmaku() }
      .onHover { if $0 { wakeHud() } }
      .task(id: activity) {
        idle = false
        do {
          try await Task.sleep(for: .seconds(3))
          if !listOpen && !settingsOpen && !statsOpen && !model.isPaused {
            idle = true
          }
        } catch {}
      }
      .sheet(
        isPresented: Binding(
          get: { showLogin && isPad },
          set: { if !$0 { showLogin = false } }
        )
      ) {
        LoginView(account: $account, avatar: $accountAvatar)
          .tint(palette.accent)
          .preferredColorScheme(.dark)
      }
      .task {
        if let value = BiliSession.cookie() {
          if let profile = try? await BiliSession.validate(value) {
            account = profile.name
            accountAvatar = profile.avatar
          } else {
            account = "登录待验证"
            accountAvatar = nil
          }
        }
      }
      .onChange(of: account) { old, new in
        if old != "" || showLogin, let source = model.current,
          source.id.hasPrefix("https://live.bilibili.com/")
        {
          model.play(source, quality: "")
        }
      }
      .onChange(of: model.current?.id) { _, _ in
        statsOpen = false
        restorePlayer()
      }
      .onChange(of: editing) { _, focused in
        // 键盘弹出时让列表占满，结果才看得见。
        if focused && phonePortrait && model.current != nil {
          withAnimation(CollapseDrag.animation(reduced: reduced)) { collapse.set(collapsed: true) }
        }
      }
      .onChange(of: ice) { _, _ in
        model.syncPresence()
      }
      .task(id: "\(scenePhase)-\(liveAlerts.revision)") {
        guard scenePhase == .active else { return }
        await liveAlerts.refreshAuthorization()
        while (liveAlerts.configured || liveAlerts.remotePaired) && !Task.isCancelled {
          if liveAlerts.remotePaired { await Task { await liveAlerts.syncRemote() }.value }
          else { await liveAlerts.poll() }
          do { try await Task.sleep(for: .seconds(liveAlerts.remotePaired ? 60 : 90)) } catch { return }
        }
      }
      .onOpenURL { liveAlerts.openNotificationURL($0) }
      .task(id: liveAlerts.pendingRoom) {
        if let source = liveAlerts.consumeRoom() { play(source) }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background {
          liveAlerts.scheduleBackground()
          UIApplication.shared.isIdleTimerDisabled = false
          if model.current == nil || model.isPaused || model.failed {
            LivePresence.shared.clear()
          }
        } else if phase == .active {
          if model.current == nil {
            LivePresence.shared.clear()
          } else {
            model.syncPresence()
          }
        }
      }
      .task(id: scaleToastSeq) {
        guard !scaleToast.isEmpty else { return }
        do {
          try await Task.sleep(for: .milliseconds(1_200))
          withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
            scaleToast = ""
          }
        } catch {}
      }
      .onReceive(NotificationCenter.default.publisher(for: UIApplication.willTerminateNotification)) { _ in
        LivePresence.shared.endAllSynchronously()
      }
      .onChange(of: phonePortrait) { _, isPortrait in
        if isPortrait { listOpen = false }
        collapse.set(collapsed: false)
      }
      .task(id: "\(input)|\(anchorRetry)") {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
          !trimmed.contains("://"),
          (try? Source.parse(trimmed)) == nil
        else {
          anchorHits = []
          anchorFailures = []
          searchingAnchors = false
          return
        }
        searchingAnchors = true
        anchorHits = []
        anchorFailures = []
        do {
          try await Task.sleep(for: .milliseconds(350))
        } catch {
          return
        }
        #if DEBUG
          if ProcessInfo.processInfo.arguments.contains("-uiTest"),
            ProcessInfo.processInfo.arguments.contains("-tvNavigationFixture") {
            anchorHits = []
            anchorFailures = []
            searchingAnchors = false
            return
          }
        #endif
        let result = await AnchorSearch.search(trimmed)
        if !Task.isCancelled {
          anchorHits = result.hits
          anchorFailures = result.unavailablePlatforms
          searchingAnchors = false
        }
      }
      .tint(palette.accent)
      .environment(\.qiliuPalette, palette)
      .frame(width: geo.size.width, height: geo.size.height)
    }
  }

  // MARK: - Shared Pieces (used by both layouts)

  var playbackActions: PlaybackActions {
    PlaybackActions(
      togglePlay: { togglePlayPause() },
      toggleMute: {
        wakeHud()
        model.muted.toggle()
      },
      toggleStats: { toggleStats() },
      toggleDanmaku: danmaku.room == nil ? nil : { toggleDanmaku() },
      danmakuOpen: danmakuOpen,
      reconnect: {
        wakeHud()
        if let current = model.current { model.play(current) }
      }
    )
  }

  func channelBrowser(mounted: Bool, unified: Bool = false) -> some View {
    ChannelBrowser(
      input: $input, error: $error, listTab: $listTab, channels: $channels, filters: $filters, tvPage: $tvPage,
      focus: $editing, mounted: mounted, anchorHits: anchorHits, anchorFailures: anchorFailures, searchingAnchors: searchingAnchors,
      onRetrySearch: { anchorRetry += 1 },
      onSubmit: submit, onPlay: play, onPlayHit: playSearchResult, unified: unified)
  }

  var lobby: some View {
    LobbyView(
      input: $input, error: $error, channels: $channels, focus: $editing, anchorHits: anchorHits,
      anchorFailures: anchorFailures, searchingAnchors: searchingAnchors, onRetrySearch: { anchorRetry += 1 }, onSubmit: submit, onPlay: play, onPlayHit: playSearchResult,
      onShowAll: { tab in
        listTab = tab
        revealList(true)
      })
  }

  // MARK: - Actions

  func play(_ source: Source) {
    model.play(source)
    restorePlayer()
    revealList(false)
  }

  /// 从主播搜索结果起播：同时清掉关键词和结果。
  func playSearchResult(_ source: Source) {
    model.play(source)
    restorePlayer()
    input = ""
    anchorHits = []
    revealList(false)
  }

  func toggleStats() {
    wakeHud()
    withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
      statsOpen.toggle()
    }
  }

  func togglePlayPause() {
    wakeHud()
    model.setPaused(!model.isPaused)
  }

  func requestOrientation(_ mask: UIInterfaceOrientationMask) {
    guard
      let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
    else { return }
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
  }

  /// 输入框回车：能识别为直播间就播放；像链接但识别失败就提示原因；否则只是关键词，收起键盘。
  func submit() {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if let source = try? Source.parse(trimmed) {
      error = ""
      input = ""
      anchorHits = []
      model.play(source)
      restorePlayer()
      revealList(false)
      return
    }
    if trimmed.contains("://")
      || trimmed.range(of: #"\.(?:com|cn|tv|net|m3u8|mp4)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    {
      do {
        _ = try Source.parse(trimmed)
      } catch {
        self.error = error.localizedDescription
      }
      return
    }
    error = ""
    editing = false
  }
}
