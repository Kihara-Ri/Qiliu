import MediaPlayer
import SwiftUI

final class QiliuAppDelegate: NSObject, UIApplicationDelegate {
  func applicationWillTerminate(_ application: UIApplication) {
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    LivePresence.shared.endAllSynchronously()
  }
}

@main
struct Qiliu: App {
  @UIApplicationDelegateAdaptor(QiliuAppDelegate.self) private var appDelegate
  @StateObject private var playback = Playback()
  var body: some Scene {
    WindowGroup {
      Viewer().environmentObject(playback).preferredColorScheme(.dark)
    }
  }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
  case general = "常规"
  case appearance = "外观与控制"
  case shortcuts = "快捷键"
  case about = "关于"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .general: "slider.horizontal.3"
    case .appearance: "circle.lefthalf.filled"
    case .shortcuts: "keyboard"
    case .about: "info.circle"
    }
  }
}

struct Viewer: View {
  @EnvironmentObject var model: Playback
  @Environment(\.accessibilityReduceMotion) var reduced
  @Environment(\.scenePhase) var scenePhase
  @State private var listOpen = false
  @State private var settingsOpen = false
  @State private var settingsTab: SettingsTab = .general
  @State private var statsOpen = false
  @State private var fillScreen = false
  @State private var scaleToast = ""
  @State private var scaleToastSeq = 0
  @AppStorage("ice") private var ice = false
  @AppStorage("gearX") private var gearX = 1.0
  @AppStorage("gearY") private var gearY = 0.0
  @State private var moving = false
  private var palette: QiliuPalette { QiliuPalette(ice: ice) }
  private var accent: Color { palette.accent }
  @AppStorage("panelAlpha") private var panelAlpha = 0.9
  @AppStorage("gearAlpha") private var gearAlpha = 1.0
  @AppStorage("idleAlpha") private var idleAlpha = 0.25
  @State private var idle = false
  @State private var activity = 0
  @State private var showLogin = false
  @State private var account = ""
  @State private var accountAvatar: URL?
  @State private var country = ""
  @State private var language = ""
  @State private var category = ""
  @State private var listTab = 0
  @State private var input = ""
  @State private var error = ""
  @State private var anchorHits = [AnchorHit]()
  @State private var searchingAnchors = false
  @State private var channels = [Source]()
  @State private var directoryError = ""
  @State private var reload = 0
  @FocusState private var editing: Bool

  private func revealList(_ visible: Bool) {
    editing = false
    withAnimation(reduced ? nil : .smooth(duration: 0.34)) {
      listOpen = visible
      if visible { settingsOpen = false }
    }
  }

  private func revealSettings(_ visible: Bool) {
    editing = false
    withAnimation(reduced ? nil : .smooth(duration: 0.28)) {
      settingsOpen = visible
      if visible { listOpen = false }
    }
  }

  private func wakeHud() {
    activity += 1
  }

  var body: some View {
    GeometryReader { geo in
      let isPad = UIDevice.current.userInterfaceIdiom == .pad
      let phonePortrait = !isPad && geo.size.height > geo.size.width

      ZStack(alignment: .top) {
        Color.black.ignoresSafeArea()

        // Single persistent video layer across portrait/landscape — zero black flash or PiP teardown on rotation.
        if model.current != nil {
          Video(player: model.player, fillScreen: !phonePortrait && fillScreen)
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
            settingsModal(size: geo.size)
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
        phoneSettingsSheet
          .tint(accent)
          .preferredColorScheme(.dark)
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
            Button("收起") {
              if settingsOpen { revealSettings(false) } else if listOpen { revealList(false) }
            }.keyboardShortcut(.escape, modifiers: [])
            Button("调高") { model.volume = min(1, model.volume + 0.05) }
              .keyboardShortcut(.upArrow, modifiers: [])
            Button("调低") { model.volume = max(0, model.volume - 0.05) }
              .keyboardShortcut(.downArrow, modifiers: [])
          }.frame(width: 0, height: 0).clipped().opacity(0).accessibilityHidden(true)
        }
      }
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
          .tint(accent)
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
      }
      .onChange(of: ice) { _, _ in
        model.syncPresence()
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .background {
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
      }
      .task(id: input) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
          !trimmed.contains("://"),
          (try? Source.parse(trimmed)) == nil
        else {
          anchorHits = []
          searchingAnchors = false
          return
        }
        searchingAnchors = true
        do {
          try await Task.sleep(for: .milliseconds(350))
        } catch {
          return
        }
        let hits = await AnchorSearch.search(trimmed)
        if !Task.isCancelled {
          anchorHits = hits
          searchingAnchors = false
        }
      }
      .tint(accent)
      .frame(width: geo.size.width, height: geo.size.height)
    }
  }

  // MARK: - iPhone Portrait Layout (Top 16:9 Video + Unobstructed Bottom Channel Browser)

  private func phonePortraitLayout(geo: GeometryProxy) -> some View {
    let videoHudVisible = !idle || model.isPaused || !model.message.isEmpty || statsOpen
    return VStack(spacing: 0) {
      if let current = model.current {
        // 16:9 Video Stage overlay pinned cleanly to the top (transparent over the persistent Video layer)
        ZStack {
          Color.clear
            .contentShape(Rectangle())
            .onTapGesture {
              if idle {
                wakeHud()
              } else {
                withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
                  idle = true
                  statsOpen = false
                }
              }
            }

          if !model.message.isEmpty {
            noticeOverlay(compact: true)
          } else {
            VStack(spacing: 0) {
              if statsOpen && model.hasDetails {
                HStack {
                  statsCard
                  Spacer()
                }
                .padding(10)
                .transition(.opacity)
              }
              Spacer()
              ZStack(alignment: .bottom) {
                LinearGradient(
                  colors: [Color.clear, Color.black.opacity(0.68)],
                  startPoint: .top, endPoint: .bottom
                )
                .frame(height: 64)
                .allowsHitTesting(false)

                portraitVideoBar(current)
                  .padding(.horizontal, 10)
                  .padding(.bottom, 8)
              }
              .opacity(videoHudVisible ? 1 : 0)
              .animation(reduced ? nil : .easeOut(duration: 0.2), value: videoHudVisible)
              .allowsHitTesting(videoHudVisible)
            }
          }
        }
        .frame(width: geo.size.width, height: geo.size.width * 9 / 16)
        .clipped()

        // Anchor Info + Quick Actions bar right below video (thumb-friendly, never covers video)
        portraitAnchorBar(current)
      } else {
        // Clean header when idle in portrait
        HStack {
          Text("想看什么？")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(palette.ink)
          Spacer()
          Button {
            revealSettings(true)
          } label: {
            Image(systemName: "gearshape.fill")
              .font(.system(size: 18, weight: .medium))
              .frame(width: 44, height: 44)
              .background(palette.fill, in: Circle())
          }
          .accessibilityLabel("打开设置")
          .accessibilityIdentifier("gear")
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)
      }

      // Always-visible channel browser below video (Search/Paste + Favorites/TV)
      channelBrowser(mounted: !settingsOpen)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.ground)
    }
    .allowsHitTesting(!settingsOpen)
    .accessibilityHidden(settingsOpen)
  }

  private func portraitAnchorBar(_ current: Source) -> some View {
    let saved = model.favorites.contains { $0.id == current.id }
    let statusText =
      !model.message.isEmpty ? (model.failed ? "连接失败" : "正在连接") : model.isPaused ? "已暂停" : "正在看"
    return HStack(spacing: 12) {
      faceView(current, size: 40)
      VStack(alignment: .leading, spacing: 2) {
        Text(cleanTitle(current.title))
          .font(.system(size: 15.5, weight: .semibold))
          .foregroundStyle(palette.ink)
          .lineLimit(1)
        HStack(spacing: 8) {
          Text(statusText)
            .foregroundStyle(statusText == "正在看" ? accent : .secondary)
          Text(platformName(current))
            .foregroundStyle(.secondary)
        }
        .font(.system(size: 12.5))
      }
      Spacer(minLength: 4)
      Button {
        model.toggle(current)
      } label: {
        Image(systemName: saved ? "bookmark.fill" : "bookmark")
          .font(.system(size: 17))
          .foregroundStyle(saved ? accent : palette.ink.opacity(0.85))
          .frame(width: 44, height: 44)
      }
      .accessibilityLabel(saved ? "取消收藏" : "收藏当前直播")

      Button {
        revealSettings(true)
      } label: {
        Image(systemName: "gearshape.fill")
          .font(.system(size: 17))
          .foregroundStyle(palette.ink.opacity(0.85))
          .frame(width: 44, height: 44)
          .background(palette.fill, in: Circle())
      }
      .accessibilityLabel("打开设置")
      .accessibilityIdentifier("gear")
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
    .background(palette.panel)
    .overlay(alignment: .bottom) {
      Rectangle().fill(palette.line).frame(height: 1)
    }
  }

  /// 竖屏画面上的控制条。375 pt 宽也放得下：只留暂停、静音、画质和全屏，
  /// 线路、播放数据和重连这些偶尔才用的操作收进「⋯」菜单。
  private func portraitVideoBar(_ current: Source) -> some View {
    HStack(spacing: 4) {
      playPauseButton(size: 42)
      muteButton(size: 42)

      Spacer(minLength: 4)

      if !model.options.isEmpty {
        qualityMenu(current, fontSize: 13.5, height: 36)
      }

      Menu {
        playbackExtras(current)
      } label: {
        Image(systemName: "ellipsis")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(statsOpen ? accent : palette.ink)
          .frame(width: 42, height: 42)
      }
      .accessibilityLabel("更多播放选项")
      .accessibilityIdentifier("more")

      Button {
        requestOrientation(.landscapeRight)
      } label: {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
          .font(.system(size: 15, weight: .medium))
          .frame(width: 42, height: 42)
      }
      .accessibilityLabel("横屏全屏")
    }
    .foregroundStyle(palette.ink)
  }

  // MARK: - Shared Playback Controls (Portrait Bar & Cinema Bar)

  private func playPauseButton(size: CGFloat) -> some View {
    Button {
      togglePlayPause()
    } label: {
      Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
        .font(.system(size: 18))
        .contentTransition(.symbolEffect(.replace))
        .frame(width: size, height: size)
    }
    .accessibilityLabel(model.isPaused ? "继续播放" : "暂停")
  }

  private func muteButton(size: CGFloat) -> some View {
    Button {
      wakeHud()
      model.muted.toggle()
    } label: {
      Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
        .font(.system(size: 16))
        .contentTransition(.symbolEffect(.replace))
        .frame(width: size, height: size)
    }
    .accessibilityLabel(model.muted ? "取消静音" : "静音")
  }

  private var currentQualityLabel: String {
    cleanQualityLabel(model.options.first(where: { $0.id == model.selected })?.label ?? "自动")
  }

  private func qualityMenu(_ current: Source, fontSize: CGFloat, height: CGFloat) -> some View {
    Menu {
      Button("自动") { model.play(current, quality: "") }
      ForEach(model.options) { opt in
        Button {
          model.play(current, quality: opt.id)
        } label: {
          if opt.id == model.selected {
            Label(cleanQualityLabel(opt.label), systemImage: "checkmark")
          } else {
            Text(cleanQualityLabel(opt.label))
          }
        }
      }
    } label: {
      Text(currentQualityLabel)
        .font(.system(size: fontSize, weight: .medium))
        .foregroundStyle(palette.ink.opacity(0.94))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(height: height)
    }
    .accessibilityLabel("画质")
    .accessibilityValue(currentQualityLabel)
    .accessibilityIdentifier("quality")
  }

  private func lineMenu(_ current: Source, fontSize: CGFloat, height: CGFloat) -> some View {
    Menu {
      lineItems(current)
    } label: {
      Text("线路 \(model.index + 1)")
        .font(.system(size: fontSize, weight: .medium))
        .foregroundStyle(palette.ink.opacity(0.94))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(height: height)
    }
  }

  @ViewBuilder
  private func lineItems(_ current: Source) -> some View {
    ForEach(model.lines.indices, id: \.self) { i in
      Button {
        model.play(current, start: i)
      } label: {
        if i == model.index {
          Label("线路 \(i + 1)", systemImage: "checkmark")
        } else {
          Text("线路 \(i + 1)")
        }
      }
    }
  }

  /// 「⋯」菜单里的次要操作。竖屏用菜单，横屏控制条地方够，仍各自单独放按钮。
  @ViewBuilder
  private func playbackExtras(_ current: Source) -> some View {
    if model.lines.count > 1 {
      Menu {
        lineItems(current)
      } label: {
        Label("线路 \(model.index + 1)", systemImage: "arrow.triangle.branch")
      }
    }
    if model.hasDetails {
      Button {
        toggleStats()
      } label: {
        Label(statsOpen ? "隐藏播放数据" : "显示播放数据", systemImage: "waveform.path.ecg")
      }
    }
    Button {
      wakeHud()
      model.play(current)
    } label: {
      Label("重新连接", systemImage: "arrow.clockwise")
    }
  }

  private func statsButton(size: CGFloat) -> some View {
    Button {
      toggleStats()
    } label: {
      Image(systemName: "waveform.path.ecg")
        .font(.system(size: 16))
        .foregroundStyle(statsOpen ? accent : palette.ink.opacity(0.92))
        .frame(width: size, height: size)
    }
    .accessibilityLabel("播放数据")
  }

  private func reconnectButton(_ current: Source, size: CGFloat) -> some View {
    Button {
      wakeHud()
      model.play(current)
    } label: {
      Image(systemName: "arrow.clockwise")
        .font(.system(size: 15, weight: .medium))
        .frame(width: size, height: size)
    }
    .accessibilityLabel("重连")
  }

  private func toggleStats() {
    wakeHud()
    withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
      statsOpen.toggle()
    }
  }

  // MARK: - Cinema Layout (iPhone Landscape & iPad)

  private func cinemaLayout(geo: GeometryProxy, isPad: Bool) -> some View {
    let drawerWidth = min(390, geo.size.width * 0.52)
    let hudVisible =
      model.current != nil
      && (!idle || model.isPaused || !model.message.isEmpty || statsOpen || listOpen || settingsOpen)
    let leadingInset = max(18, geo.safeAreaInsets.leading + 8)
    let trailingInset = max(14, geo.safeAreaInsets.trailing + 8)

    return ZStack(alignment: .trailing) {
      if model.current != nil {
        Color.clear
          .ignoresSafeArea()
          .contentShape(Rectangle())
          .onTapGesture {
            if listOpen {
              revealList(false)
            } else if settingsOpen {
              revealSettings(false)
            } else if idle {
              wakeHud()
            } else {
              withAnimation(reduced ? nil : .easeOut(duration: 0.2)) {
                idle = true
                statsOpen = false
              }
            }
          }
          .simultaneousGesture(
            MagnifyGesture()
              .onEnded { value in
                let nextFill = value.magnification > 1.08 ? true : (value.magnification < 0.92 ? false : fillScreen)
                if nextFill != fillScreen {
                  fillScreen = nextFill
                  withAnimation(reduced ? nil : .easeOut(duration: 0.16)) {
                    scaleToast = fillScreen ? "已铺满屏幕" : "完整画面"
                  }
                  scaleToastSeq += 1
                }
              }
          )
      }

      if model.current == nil {
        lobbyView
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .allowsHitTesting(!listOpen && !settingsOpen)
          .accessibilityHidden(listOpen || settingsOpen)
      } else if !model.message.isEmpty {
        noticeOverlay(compact: false)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      // Subtle top/bottom gradient scrim when HUD is visible
      if model.current != nil {
        VStack(spacing: 0) {
          LinearGradient(
            colors: [Color.black.opacity(0.56), Color.clear],
            startPoint: .top, endPoint: .bottom
          )
          .frame(height: 100)
          Spacer()
          LinearGradient(
            colors: [Color.clear, Color.black.opacity(0.5)],
            startPoint: .top, endPoint: .bottom
          )
          .frame(height: 100)
        }
        .ignoresSafeArea()
        .opacity(hudVisible ? 1 : 0)
        .animation(reduced ? nil : .easeOut(duration: 0.22), value: hudVisible)
        .allowsHitTesting(false)
      }

      // Top-left Now Playing title + anchor avatar
      if let current = model.current {
        VStack(spacing: 0) {
          HStack(alignment: .center) {
            nowTitle(current)
            Spacer(minLength: 120)
          }
          .padding(.leading, leadingInset)
          .padding(.trailing, trailingInset)
          .padding(.top, 14)
          Spacer()
        }
        .opacity(hudVisible ? 1 : 0)
        .animation(reduced ? nil : .easeOut(duration: 0.22), value: hudVisible)
        .allowsHitTesting(hudVisible && !listOpen && !settingsOpen)
      }

      // Bottom floating glass control bar + optional stats popover
      if let current = model.current {
        VStack(spacing: 10) {
          Spacer()
          if statsOpen && model.hasDetails {
            statsCard
              .transition(.opacity.combined(with: .move(edge: .bottom)))
          }
          controlBar(current, showVolumeSlider: isPad && geo.size.width >= 520, isPhoneLandscape: !isPad)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .opacity(hudVisible ? 1 : 0)
        .animation(reduced ? nil : .easeOut(duration: 0.22), value: hudVisible)
        .allowsHitTesting(hudVisible && !listOpen && !settingsOpen)
      }

      // Backdrop for right-side drawer
      if listOpen {
        Color.black.opacity(0.36).ignoresSafeArea()
          .onTapGesture { revealList(false) }
          .transition(.opacity)
      }

      // Right-side channel list drawer (slides from right, matching top-right list button!)
      channelBrowser(mounted: listOpen)
        .padding(.top, 64)
        .frame(width: drawerWidth, height: geo.size.height, alignment: .top)
        .background {
          RoundedRectangle(cornerRadius: 22)
            .fill(.regularMaterial)
            .opacity(panelAlpha)
        }
        .overlay {
          RoundedRectangle(cornerRadius: 22)
            .stroke(palette.line, lineWidth: 1)
        }
        .modifier(
          DrawerMotion(
            animatableData: listOpen ? 1 : 0,
            hidden: CGSize(width: drawerWidth + geo.safeAreaInsets.trailing, height: 0)
          )
        )
        .allowsHitTesting(listOpen)
        .accessibilityHidden(!listOpen)

      // Top-right decoupled List + Gear controls (comfortable 44pt targets)
      if !settingsOpen {
        HStack(spacing: 10) {
          Button {
            if !moving { revealList(!listOpen) }
          } label: {
            Image(systemName: "line.3.horizontal")
              .font(.system(size: 17, weight: .semibold))
              .frame(width: 44, height: 44)
              .background(.ultraThinMaterial, in: Circle())
              .overlay(Circle().stroke(palette.line, lineWidth: 1))
          }
          .keyboardShortcut("i", modifiers: editing ? [.command, .shift] : [])
          .accessibilityLabel(listOpen ? "收起列表" : "打开列表")
          .accessibilityIdentifier("list")

          Button {
            if !moving { revealSettings(!settingsOpen) }
          } label: {
            Image(systemName: "gearshape.fill")
              .font(.system(size: 18, weight: .medium))
              .rotationEffect(.degrees(settingsOpen ? 90 : 0))
              .frame(width: 44, height: 44)
              .background(.ultraThinMaterial, in: Circle())
              .overlay(Circle().stroke(palette.line, lineWidth: 1))
          }
          .keyboardShortcut(",", modifiers: editing ? [.command, .shift] : [])
          .accessibilityLabel(settingsOpen ? "关闭设置" : "打开设置")
          .accessibilityIdentifier("gear")
        }
        .opacity(
          isPad
            ? (moving || listOpen || !idle || model.current == nil ? gearAlpha : idleAlpha)
            : (hudVisible || model.current == nil ? 1 : 0)
        )
        .animation(reduced ? nil : .easeOut(duration: 0.22), value: isPad ? idle : hudVisible)
        .allowsHitTesting(isPad || hudVisible || model.current == nil)
        .modifier(ControlPosition(bounds: geo.size, enabled: isPad && moving, x: $gearX, y: $gearY))
        .padding(.leading, leadingInset)
        .padding(.trailing, trailingInset)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .zIndex(4)
      }

      if moving {
        Button("拖动控件后点此完成") {
          moving = false
          revealSettings(true)
        }
        .buttonStyle(.borderedProminent)
        .foregroundStyle(palette.onAccent)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
      }
    }
  }

  // MARK: - Home Lobby (Landscape & iPad idle)

  private var lobbyView: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text("想看什么？")
          .font(.system(size: 26, weight: .semibold))
          .foregroundStyle(palette.ink)

        HStack(spacing: 10) {
          Image(systemName: "magnifyingglass")
            .foregroundStyle(.secondary)
          TextField("粘贴直播间链接，或搜索频道", text: $input)
            .focused($editing)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.go)
            .onSubmit { submit() }
            .accessibilityIdentifier("lobby-search")
          if !input.isEmpty {
            Button {
              input = ""
              error = ""
            } label: {
              Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
          }
          PasteButton(payloadType: String.self) { strings in
            input = strings.first ?? ""
            error = ""
          }
          .labelStyle(.iconOnly)
        }
        .padding(.horizontal, 14)
        .frame(height: 50)
        .background(palette.fill, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
          RoundedRectangle(cornerRadius: 14)
            .stroke(palette.line, lineWidth: 1)
        )

        if !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          if let parsed = try? Source.parse(input) {
            HStack(spacing: 12) {
              faceView(parsed, size: 36)
              Text(cleanTitle(parsed.title))
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
              Spacer()
              Button("播放") { submit() }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(palette.onAccent)
            }
            .padding(12)
            .background(palette.fill, in: RoundedRectangle(cornerRadius: 12))
          } else if !error.isEmpty {
            Text(error).font(.footnote).foregroundStyle(palette.danger)
          } else {
            anchorSearchSection(compact: true)
          }
        }

        // 优先收藏里现在能看的，没有就给电视频道（与桌面首页一致，最多 4 条）。
        let watchable = model.favorites.filter { favoriteGroup($0) == .live }
        let quickItems = watchable.isEmpty ? Array(Source.tv.prefix(4)) : Array(watchable.prefix(4))
        let quickTitle =
          !watchable.isEmpty
          ? "收藏里现在能看的" : model.favorites.isEmpty ? "或者先看看电视" : "收藏暂时都没开播，先看看电视"
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(quickTitle)
              .font(.footnote)
              .foregroundStyle(.secondary)
              .contentTransition(.opacity)
            Spacer()
            Button(model.favorites.isEmpty ? "全部频道" : "全部收藏") {
              listTab = model.favorites.isEmpty ? 1 : 0
              revealList(true)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
          }
          .padding(.horizontal, 4)

          VStack(spacing: 4) {
            ForEach(quickItems) { item in
              row(item, compact: true)
                .transition(.opacity)
            }
          }
        }
        .animation(reduced ? nil : .smooth(duration: 0.3), value: quickItems.map(\.id))
      }
      .frame(maxWidth: 500, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 76)
      .padding(.bottom, 32)
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.immediately)
    .task {
      // 首页不挂载收藏列表，这里补查一次还没有状态的收藏，快捷入口才能按开播筛选。
      for item in model.favorites where model.statuses[item.id] == nil {
        if Task.isCancelled { return }
        await model.refreshFavorite(item)
      }
    }
  }

  // MARK: - Top-left Now Playing Title (Cinema)

  private func nowTitle(_ current: Source) -> some View {
    let saved = model.favorites.contains { $0.id == current.id }
    let statusText =
      !model.message.isEmpty ? (model.failed ? "连接失败" : "正在连接") : model.isPaused ? "已暂停" : "正在看"
    return HStack(spacing: 10) {
      faceView(current, size: 38)
      VStack(alignment: .leading, spacing: 2) {
        Text(cleanTitle(current.title))
          .font(.system(size: 15.5, weight: .semibold))
          .foregroundStyle(palette.ink)
          .lineLimit(1)
          .shadow(color: .black.opacity(0.55), radius: 4, y: 1)
        HStack(spacing: 8) {
          Text(statusText)
            .foregroundStyle(statusText == "正在看" ? accent : .secondary)
          Text(platformName(current))
            .foregroundStyle(palette.ink.opacity(0.75))
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
      }
      Button {
        model.toggle(current)
      } label: {
        Image(systemName: saved ? "bookmark.fill" : "bookmark")
          .font(.system(size: 16))
          .foregroundStyle(saved ? accent : palette.ink.opacity(0.88))
          .frame(width: 40, height: 40)
      }
      .accessibilityLabel(saved ? "取消收藏" : "收藏当前直播")
    }
  }

  // MARK: - Centered Loading / Error Overlay

  private func noticeOverlay(compact: Bool) -> some View {
    ZStack {
      RadialGradient(
        colors: [
          (model.failed ? palette.danger : accent).opacity(0.12),
          Color.clear,
        ],
        center: .center,
        startRadius: 8,
        endRadius: compact ? 140 : 240
      )

      VStack(spacing: compact ? 8 : 12) {
        ZStack {
          OrbitalRing(active: !model.failed && !reduced, color: model.failed ? palette.danger.opacity(0.45) : accent)
            .frame(width: compact ? 52 : 68, height: compact ? 52 : 68)
          if let current = model.current {
            faceView(current, size: compact ? 40 : 52)
          }
        }

        Text(model.failed ? "连接失败" : "正在连接直播")
          .font(.system(size: compact ? 16 : 20, weight: .semibold))
          .foregroundStyle(palette.ink)

        Text(humanizeMessage(model.message))
          .font(.system(size: compact ? 12.5 : 13.5))
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .lineLimit(2)
          .frame(maxWidth: 280)

        if model.failed, let source = model.current {
          HStack(spacing: 10) {
            Button("立即重试") { model.play(source) }
              .buttonStyle(.borderedProminent)
              .foregroundStyle(palette.onAccent)
            if !compact {
              Button("看别的") { revealList(true) }
                .buttonStyle(.bordered)
            }
          }
          .padding(.top, 2)
        }
      }
      .padding(16)
    }
  }

  // MARK: - Bottom Floating Control Bar (Cinema)

  private func controlBar(_ current: Source, showVolumeSlider: Bool, isPhoneLandscape: Bool) -> some View {
    HStack(spacing: 4) {
      playPauseButton(size: 44)
      muteButton(size: 44)

      if showVolumeSlider {
        SlimVolumeSlider(value: $model.volume)
          .frame(width: 86, height: 44)
          .padding(.trailing, 4)
      }

      if !model.options.isEmpty {
        qualityMenu(current, fontSize: 14, height: 40)
      }

      if model.lines.count > 1 {
        lineMenu(current, fontSize: 14, height: 40)
      }

      if model.hasDetails {
        statsButton(size: 44)
      }

      reconnectButton(current, size: 44)

      if isPhoneLandscape {
        Button {
          requestOrientation(.portrait)
        } label: {
          Image(systemName: "arrow.down.right.and.arrow.up.left")
            .font(.system(size: 15, weight: .medium))
            .frame(width: 44, height: 44)
        }
        .accessibilityLabel("退出全屏")
      }
    }
    .foregroundStyle(palette.ink)
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(
      Capsule()
        .stroke(palette.line, lineWidth: 1)
    )
    .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
  }

  private var statsCard: some View {
    TimelineView(.periodic(from: .now, by: 1)) { _ in
      VStack(alignment: .leading, spacing: 6) {
        Text("播放数据")
          .font(.caption.weight(.semibold))
          .foregroundStyle(accent)
        Text(model.details)
          .font(.caption.monospacedDigit())
          .foregroundStyle(palette.ink.opacity(0.88))
          .frame(maxWidth: 320, alignment: .leading)
      }
      .padding(12)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
      .overlay(
        RoundedRectangle(cornerRadius: 14)
          .stroke(palette.line, lineWidth: 1)
      )
    }
  }

  // MARK: - Unified Channel Browser (Docked below video in Portrait / Right Drawer in Landscape & iPad)

  private func channelBrowser(mounted: Bool) -> some View {
    VStack(spacing: 12) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .font(.footnote)
          .foregroundStyle(.secondary)
        if mounted {
          TextField("搜索主播、频道，或粘贴链接", text: $input)
            .focused($editing)
            .keyboardType(.default)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .onSubmit { submit() }
            .accessibilityIdentifier("address")
        } else {
          Text(input.isEmpty ? "搜索主播、频道，或粘贴链接" : input)
            .foregroundStyle(input.isEmpty ? .secondary : .primary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if !input.isEmpty {
          Button {
            input = ""
            error = ""
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }
        }
        PasteButton(payloadType: String.self) { strings in
          input = strings.first ?? ""
          error = ""
        }
        .labelStyle(.iconOnly)
      }
      .padding(.horizontal, 12)
      .frame(height: 44)
      .background(palette.fill, in: RoundedRectangle(cornerRadius: 12))

      let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty, let parsed = try? Source.parse(trimmed) {
        HStack(spacing: 10) {
          faceView(parsed, size: 34)
          Text(cleanTitle(parsed.title))
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
          Spacer()
          Button {
            if !model.favorites.contains(where: { $0.id == parsed.id }) {
              model.toggle(parsed)
            }
            error = ""
            listTab = 0
          } label: {
            Image(systemName: "bookmark")
              .frame(width: 40, height: 40)
          }
          .accessibilityLabel("仅收藏链接")
          Button("播放") { submit() }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(palette.onAccent)
            .accessibilityIdentifier("play")
        }
        .padding(10)
        .background(palette.fill, in: RoundedRectangle(cornerRadius: 12))
      } else if !error.isEmpty {
        Text(error)
          .font(.footnote)
          .foregroundStyle(palette.danger)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      let isKeywordSearch =
        !trimmed.isEmpty && !trimmed.contains("://") && (try? Source.parse(trimmed)) == nil

      if isKeywordSearch {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            anchorSearchSection(compact: false)

            let matchedFavs = model.favorites.filter {
              $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.id.localizedCaseInsensitiveContains(trimmed)
            }
            if !matchedFavs.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                Text("收藏")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 8)
                ForEach(matchedFavs) { item in
                  row(item, compact: false)
                }
              }
            }

            let matchedTv = (Source.tv + channels).filter {
              $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.id.localizedCaseInsensitiveContains(trimmed)
            }.prefix(20)
            if !matchedTv.isEmpty {
              VStack(alignment: .leading, spacing: 4) {
                Text("电视频道")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .padding(.horizontal, 8)
                ForEach(Array(matchedTv)) { item in
                  row(item, compact: false)
                }
              }
            }
          }
        }
        .scrollDismissesKeyboard(.immediately)
      } else {
        Picker("选台列表", selection: $listTab) {
          Text("收藏").tag(0)
          Text("电视").tag(1)
        }
        .pickerStyle(.segmented)
        .onChange(of: listTab) { editing = false }

        if listTab == 0 {
          if model.favorites.isEmpty {
            ContentUnavailableView(
              "暂无收藏",
              systemImage: "bookmark",
              description: Text("轻点直播间或频道旁的书签即可收藏")
            )
          } else {
            favoriteList(active: mounted)
          }
        } else {
          if !channels.isEmpty {
            HStack(spacing: 8) {
              filter("地区", values: channels.compactMap(\.country), selection: $country)
              filter("语言", values: channels.flatMap { $0.languages ?? [] }, selection: $language)
              filter("分类", values: channels.flatMap { $0.categories ?? [] }, selection: $category)
              Spacer()
              if !country.isEmpty || !language.isEmpty || !category.isEmpty {
                Button("重置") {
                  country = ""
                  language = ""
                  category = ""
                }
                .font(.caption)
              }
            }
            .font(.subheadline)
          }
          if channels.isEmpty {
            if directoryError.isEmpty {
              ProgressView("加载电视频道目录…")
                .font(.footnote)
                .padding(.vertical, 8)
            } else {
              Button("目录加载失败，点此重试") { reload += 1 }
                .font(.footnote)
            }
          }
          rows(
            (Source.tv + channels).filter {
              (country.isEmpty || $0.country == country)
                && (language.isEmpty || $0.languages?.contains(language) == true)
                && (category.isEmpty || $0.categories?.contains(category) == true)
            }
          )
          .task(id: reload) {
            guard channels.isEmpty else { return }
            directoryError = ""
            do { channels = try await Directory.load() } catch {
              if !Task.isCancelled { directoryError = error.localizedDescription }
            }
          }
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, 12)
    .padding(.bottom, 12)
  }

  // MARK: - Native iOS Settings Sheet (iPhone)

  private var phoneSettingsSheet: some View {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.5"
    return NavigationStack {
      Form {
        Section {
          HStack(spacing: 12) {
            accountAvatarView
            VStack(alignment: .leading, spacing: 2) {
              Text("Bilibili 账号").font(.body.weight(.medium))
              Text(account.isEmpty ? "未登录" : account)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if account.isEmpty {
              Button("登录") { showLogin = true }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("login")
            } else {
              Button("退出登录", role: .destructive) {
                do {
                  try BiliSession.logout()
                  account = ""
                  accountAvatar = nil
                } catch { self.account = error.localizedDescription }
              }
              .buttonStyle(.bordered)
            }
          }
        } header: {
          Text("账号")
        } footer: {
          Text("登录后使用账号可用的最高画质，支持直接跳转本机哔哩哔哩确认授权。")
        }

        Section("播放") {
          Toggle("启动时继续播放", isOn: $model.resume)
        }

        Section("外观") {
          Picker("主题配色", selection: $ice) {
            Text("暖色").tag(false)
            Text("冰蓝").tag(true)
          }
          .pickerStyle(.segmented)
        }

        Section("关于") {
          LabeledContent("版本", value: "Qiliu \(version)")
          LabeledContent("开源协议", value: "AGPL-3.0-only")
          NavigationLink("使用说明") {
            List {
              Section("画质与线路") {
                Text("优先自动选择可用清晰度与当前线路，网络波动时自动重连并在连续失败后换线。")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
              Section("电视频道") {
                Text("公开目录来自 iptv-org，部分频道存在地区限制，无法播放时可尝试切换线路。")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
              Section("数据与隐私") {
                Text("收藏仅保存在本机，Bilibili 登录凭据单独存放在系统安全钥匙串中。")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
            }
            .navigationTitle("使用说明")
            .navigationBarTitleDisplayMode(.inline)
          }
        }
      }
      .scrollContentBackground(.hidden)
      .background(palette.ground)
      .navigationTitle("设置")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成") { settingsOpen = false }
            .accessibilityLabel("关闭设置")
        }
      }
      .sheet(isPresented: $showLogin) {
        LoginView(account: $account, avatar: $accountAvatar)
          .tint(accent)
          .preferredColorScheme(.dark)
      }
    }
  }

  private var accountAvatarView: some View {
    ZStack {
      Circle().fill(palette.fillStrong)
      if let url = accountAvatar {
        AsyncImage(url: url) { phase in
          switch phase {
          case .success(let image):
            image.resizable().scaledToFill()
          default:
            Text("B").font(.subheadline.weight(.semibold))
          }
        }
      } else {
        Text("B").font(.subheadline.weight(.semibold))
      }
    }
    .frame(width: 38, height: 38)
    .clipShape(Circle())
    .overlay(Circle().stroke(palette.line, lineWidth: 1))
  }

  // MARK: - Independent 2-Column Settings Modal (iPad)

  /// iPad 居中的双栏设置弹窗。iPhone 用系统表单（phoneSettingsSheet）。
  private func settingsModal(size: CGSize) -> some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        Text("设置")
          .font(.headline)
          .padding(.horizontal, 10)
          .padding(.bottom, 8)
        ForEach(SettingsTab.allCases) { tab in
          Button {
            settingsTab = tab
          } label: {
            HStack(spacing: 9) {
              Image(systemName: tab.icon)
                .font(.system(size: 14))
                .foregroundStyle(settingsTab == tab ? accent : .secondary)
                .frame(width: 18)
              Text(tab.rawValue)
                .font(.system(size: 13.5, weight: settingsTab == tab ? .semibold : .medium))
              Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(
              settingsTab == tab ? palette.fillStrong : Color.clear,
              in: RoundedRectangle(cornerRadius: 9)
            )
          }
          .foregroundStyle(settingsTab == tab ? palette.ink : .secondary)
        }
        Spacer()
      }
      .padding(14)
      .frame(width: 164)
      .background(palette.fillSubtle)
      .overlay(alignment: .trailing) {
        Rectangle().fill(palette.line).frame(width: 1)
      }

      VStack(spacing: 0) {
        HStack {
          Text(settingsTab.rawValue)
            .font(.system(size: 15, weight: .semibold))
          Spacer()
          Button {
            revealSettings(false)
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(.secondary)
              .frame(width: 34, height: 34)
              .background(palette.fill, in: RoundedRectangle(cornerRadius: 8))
          }
          .accessibilityLabel("关闭设置")
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
        .overlay(alignment: .bottom) {
          Rectangle().fill(palette.line).frame(height: 1)
        }

        ScrollView {
          settingsPane(wide: true)
            .padding(18)
        }
      }
    }
    .frame(width: min(680, size.width - 48), height: min(470, size.height - 56))
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    .overlay(
      RoundedRectangle(cornerRadius: 18)
        .stroke(palette.line, lineWidth: 1)
    )
    .shadow(color: .black.opacity(0.55), radius: 32, y: 12)
  }

  @ViewBuilder
  private func settingsPane(wide: Bool) -> some View {
    switch settingsTab {
    case .general:
      VStack(spacing: 12) {
        settingCard {
          HStack(spacing: 12) {
            accountAvatarView
            VStack(alignment: .leading, spacing: 2) {
              Text("Bilibili 账号").font(.subheadline.weight(.semibold))
              Text(account.isEmpty ? "未登录" : account)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if account.isEmpty {
              Button("登录") { showLogin = true }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("login")
            } else {
              Button("退出登录") {
                do {
                  try BiliSession.logout()
                  account = ""
                  accountAvatar = nil
                } catch { self.account = error.localizedDescription }
              }
              .buttonStyle(.bordered)
            }
          }
          Text("登录后使用账号可用的最高画质，凭据只保存在当前设备钥匙串中。")
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        settingCard {
          Toggle(isOn: $model.resume) {
            VStack(alignment: .leading, spacing: 2) {
              Text("启动时继续播放").font(.subheadline.weight(.semibold))
              Text("打开应用时自动恢复上次观看的直播间或频道").font(.caption).foregroundStyle(.secondary)
            }
          }
        }
      }

    case .appearance:
      VStack(spacing: 12) {
        settingCard {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text("主题配色").font(.subheadline.weight(.semibold))
              Text("作用于控制条、列表与弹窗强调色").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("配色", selection: $ice) {
              Text("暖色").tag(false)
              Text("冰蓝").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 140)
          }
        }

        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: wide ? 2 : 1)
        LazyVGrid(columns: columns, spacing: 12) {
          settingCard {
            HStack {
              Text("面板不透明度").font(.subheadline.weight(.medium))
              Spacer()
              Text(panelAlpha, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Slider(value: $panelAlpha, in: 0.4...1)
            Text("调节横屏与 iPad 选台侧栏的磨砂通透程度。").font(.caption).foregroundStyle(.secondary)
          }

          settingCard {
            HStack {
              Text("按钮可见度").font(.subheadline.weight(.medium))
              Spacer()
              Text(gearAlpha, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Slider(value: $gearAlpha, in: 0.25...1)
            HStack {
              Text("静止时可见度").font(.subheadline.weight(.medium))
              Spacer()
              Text(idleAlpha, format: .percent.precision(.fractionLength(0)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            Slider(value: $idleAlpha, in: 0.05...1)
            HStack(spacing: 8) {
              if wide {
                Button("调整位置") {
                  moving = true
                  revealSettings(false)
                }
                .buttonStyle(.bordered)
              }
              Button("恢复默认") {
                gearX = 1
                gearY = 0
                ice = false
                panelAlpha = 0.9
                gearAlpha = 1
                idleAlpha = 0.25
              }
              .buttonStyle(.bordered)
            }
          }
        }
      }

    case .shortcuts:
      let shortcuts: [(String, [String])] = [
        ("暂停 / 继续播放", ["Space"]),
        ("静音 / 取消静音", ["M"]),
        ("调节音量", ["↑", "↓"]),
        ("打开 / 关闭选台列表", ["I"]),
        ("打开 / 关闭设置", [","]),
        ("搜索或粘贴链接", ["⌘", "L"]),
        ("返回或关闭弹窗", ["Esc"]),
      ]
      let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: wide ? 2 : 1)
      VStack(alignment: .leading, spacing: 12) {
        LazyVGrid(columns: columns, spacing: 8) {
          ForEach(shortcuts, id: \.0) { item in
            HStack {
              Text(item.0).font(.subheadline)
              Spacer()
              HStack(spacing: 4) {
                ForEach(item.1, id: \.self) { key in
                  Text(key)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 7)
                    .frame(minWidth: 24, minHeight: 24)
                    .background(palette.fillStrong, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                      RoundedRectangle(cornerRadius: 6)
                        .stroke(palette.line, lineWidth: 1)
                    )
                }
              }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
              RoundedRectangle(cornerRadius: 10)
                .stroke(palette.line, lineWidth: 1)
            )
          }
        }
        Text("外接键盘支持以上快捷键；轻点视频画面可唤出或收起控制条。")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

    case .about:
      let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.5"
      let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: wide ? 2 : 1)
      VStack(alignment: .leading, spacing: 12) {
        settingCard {
          HStack(spacing: 12) {
            Image(systemName: "viewfinder.circle.fill")
              .font(.system(size: 32))
              .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
              Text("栖流").font(.headline)
              HStack(spacing: 10) {
                Text("Qiliu \(version)")
                Text("AGPL-3.0-only")
              }
              .font(.caption)
              .foregroundStyle(.secondary)
            }
          }
        }

        LazyVGrid(columns: columns, spacing: 10) {
          settingCard {
            Text("画质与线路").font(.subheadline.weight(.semibold))
            Text("优先自动选择可用清晰度与当前线路，网络波动时自动重连并在连续失败后换线。")
              .font(.caption).foregroundStyle(.secondary)
          }
          settingCard {
            Text("电视频道").font(.subheadline.weight(.semibold))
            Text("公开目录来自 iptv-org，部分频道存在地区限制，放不出来时可尝试换线。")
              .font(.caption).foregroundStyle(.secondary)
          }
        }
        settingCard {
          Text("数据与隐私").font(.subheadline.weight(.semibold))
          Text("收藏仅保存在本机，Bilibili 登录凭据单独存放在系统安全钥匙串中。")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }

  private func settingCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8, content: content)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14)
      .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 12))
      .overlay(
        RoundedRectangle(cornerRadius: 12)
          .stroke(palette.line, lineWidth: 1)
      )
  }

  // MARK: - Shared Rows & Helpers

  @ViewBuilder
  private func anchorSearchSection(compact: Bool) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text("主播（虎牙 / Bilibili / 斗鱼）")
          .font(.caption)
          .foregroundStyle(.secondary)
        if searchingAnchors {
          ProgressView().controlSize(.mini)
        }
      }
      .padding(.horizontal, 8)

      if anchorHits.isEmpty && !searchingAnchors {
        Text("未找到相关主播，可换个关键词或直接粘贴直播间链接。")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
      } else {
        ForEach(compact ? Array(anchorHits.prefix(6)) : anchorHits) { hit in
          anchorRow(hit, compact: compact)
        }
      }
    }
  }

  private func anchorRow(_ hit: AnchorHit, compact: Bool) -> some View {
    let saved = model.favorites.contains { $0.id == hit.source.id }
    let isCurrent = model.current?.id == hit.source.id
    return HStack(spacing: 10) {
      Button {
        model.play(hit.source)
        input = ""
        anchorHits = []
        revealList(false)
      } label: {
        HStack(spacing: 11) {
          faceView(hit.source, size: 38)
          VStack(alignment: .leading, spacing: 2) {
            Text(hit.source.title)
              .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
              .foregroundStyle(.primary)
              .lineLimit(1)
            HStack(spacing: 8) {
              Text(hit.live ? "直播中" : "未开播")
                .foregroundStyle(hit.live ? palette.live : .secondary)
              Text(hit.platform)
                .foregroundStyle(.secondary)
              if !hit.category.isEmpty {
                Text(hit.category)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
            }
            .font(.caption)
          }
          Spacer(minLength: 4)
          if isCurrent {
            Image(systemName: "waveform")
              .font(.caption)
              .foregroundStyle(accent)
          }
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 52 : 56, alignment: .leading)
        .contentShape(Rectangle())
      }
      .accessibilityLabel(hit.source.title)

      Button {
        model.toggle(hit.source)
      } label: {
        Image(systemName: saved ? "bookmark.fill" : "bookmark")
          .font(.system(size: 15))
          .foregroundStyle(saved ? accent : .secondary)
          .frame(width: 44, height: 44)
      }
      .accessibilityLabel(saved ? "取消收藏" : "收藏频道")
    }
    .padding(.horizontal, 8)
    .background(
      isCurrent ? palette.accentSoft : Color.clear,
      in: RoundedRectangle(cornerRadius: 10)
    )
  }

  private func filter(_ title: String, values: [String], selection: Binding<String>) -> some View {
    Menu {
      Picker(title, selection: selection) {
        Text("全部" + title).tag("")
        ForEach(Set(values).sorted(), id: \.self) { value in
          Text(
            title == "地区"
              ? Locale.current.localizedString(forRegionCode: value) ?? value
              : title == "语言"
                ? Locale.current.localizedString(forLanguageCode: value) ?? value : value
          ).tag(value)
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(selection.wrappedValue.isEmpty ? "全部" + title : selection.wrappedValue)
          .lineLimit(1)
        Image(systemName: "chevron.down").font(.system(size: 10))
      }
      .font(.caption.weight(.medium))
      .padding(.horizontal, 10)
      .frame(height: 34)
      .background(palette.fill, in: RoundedRectangle(cornerRadius: 8))
    }
    .foregroundStyle(.primary)
  }

  private func rows(_ items: [Source]) -> some View {
    ScrollView {
      LazyVStack(spacing: 2) {
        ForEach(items) { item in
          row(item, compact: false)
        }
      }
    }
    .scrollDismissesKeyboard(.immediately)
  }

  // MARK: - Favorites Grouping (same rules as desktop src/ui/sources.ts)

  private enum FavoriteGroup {
    case live, unknown, offline
  }

  /// 电视频道和正在顺利播放的收藏算作「现在能看」；其余看最近一次查询的开播状态。
  private func favoriteGroup(_ source: Source) -> FavoriteGroup {
    if source.id == model.current?.id, model.message.isEmpty, !model.failed { return .live }
    if isTelevision(source) { return .live }
    switch model.statuses[source.id] ?? "" {
    case "直播中", "回放": return .live
    case "未开播": return .offline
    default: return .unknown
    }
  }

  /// 收藏页：分「现在能看 / 暂时查不到状态 / 未开播」。一个直播间的状态都还没查到时，
  /// 分组只是猜测，先按收藏顺序平铺。每组内部保持收藏顺序，播放不会改变位置。
  private func favoriteList(active: Bool) -> some View {
    let favorites = model.favorites
    let groups = favorites.map { favoriteGroup($0) }
    let known = zip(favorites, groups).contains { !isTelevision($0.0) && $0.1 != .unknown }
    let layoutKey = known ? zip(favorites, groups).map { "\($0.0.id)|\($0.1)" } : favorites.map(\.id)
    return ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
        if known {
          favoriteSection("现在能看", zip(favorites, groups).filter { $0.1 == .live }.map { $0.0 }, active: active)
          favoriteSection("暂时查不到状态", zip(favorites, groups).filter { $0.1 == .unknown }.map { $0.0 }, active: active)
          favoriteSection("未开播", zip(favorites, groups).filter { $0.1 == .offline }.map { $0.0 }, active: active)
        } else {
          ForEach(favorites) { item in
            favoriteRow(item, active: active)
          }
        }
      }
      .animation(reduced ? nil : .smooth(duration: 0.3), value: layoutKey)
    }
    .scrollDismissesKeyboard(.immediately)
  }

  @ViewBuilder
  private func favoriteSection(_ title: String, _ items: [Source], active: Bool) -> some View {
    if !items.isEmpty {
      Text(title)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 2)
      ForEach(items) { item in
        favoriteRow(item, active: active)
      }
    }
  }

  /// 可见的收藏行每 90 秒查一次开播状态；列表收起时停止。
  private func favoriteRow(_ item: Source, active: Bool) -> some View {
    row(item, compact: false)
      .task(id: active) {
        while active && !Task.isCancelled {
          await model.refreshFavorite(item)
          do { try await Task.sleep(for: .seconds(90)) } catch { return }
        }
      }
  }

  private func row(_ source: Source, compact: Bool) -> some View {
    let saved = model.favorites.contains { $0.id == source.id }
    let isCurrent = model.current?.id == source.id
    return HStack(spacing: 10) {
      Button {
        model.play(source)
        revealList(false)
      } label: {
        HStack(spacing: 11) {
          faceView(source, size: 38)
          VStack(alignment: .leading, spacing: 2) {
            Text(cleanTitle(source.title))
              .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
              .foregroundStyle(.primary)
              .lineLimit(1)
            HStack(spacing: 8) {
              Text(platformName(source))
                .foregroundStyle(.secondary)
              if let status = model.statuses[source.id] {
                Text(status)
                  .foregroundStyle(status == "直播中" ? palette.live : .secondary)
              }
            }
            .font(.caption)
          }
          Spacer(minLength: 4)
          if isCurrent {
            Image(systemName: "waveform")
              .font(.caption)
              .foregroundStyle(accent)
          }
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 52 : 56, alignment: .leading)
        .contentShape(Rectangle())
      }
      .accessibilityLabel(cleanTitle(source.title))

      Button {
        model.toggle(source)
      } label: {
        Image(systemName: saved ? "bookmark.fill" : "bookmark")
          .font(.system(size: 15))
          .foregroundStyle(saved ? accent : .secondary)
          .frame(width: 44, height: 44)
      }
      .accessibilityLabel(saved ? "取消收藏" : "收藏频道")
    }
    .padding(.horizontal, 8)
    .background(
      isCurrent ? palette.accentSoft : Color.clear,
      in: RoundedRectangle(cornerRadius: 10)
    )
  }

  private func faceView(_ source: Source, size: CGFloat) -> some View {
    let tv = isTelevision(source)
    let corner: CGFloat = tv ? size * 0.25 : size / 2
    return ZStack {
      RoundedRectangle(cornerRadius: corner)
        .fill(tv ? palette.fill : palette.fillStrong)
      if let url = source.avatar {
        AsyncImage(url: url) { phase in
          switch phase {
          case .success(let image):
            if tv {
              image.resizable().scaledToFit().padding(size * 0.12)
            } else {
              image.resizable().scaledToFill()
            }
          default:
            faceFallback(source, tv: tv, size: size)
          }
        }
      } else {
        faceFallback(source, tv: tv, size: size)
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: corner))
    .overlay(
      RoundedRectangle(cornerRadius: corner)
        .stroke(palette.line, lineWidth: 1)
    )
  }

  @ViewBuilder
  private func faceFallback(_ source: Source, tv: Bool, size: CGFloat) -> some View {
    if tv {
      Image(systemName: "tv")
        .font(.system(size: size * 0.42))
        .foregroundStyle(.secondary)
    } else {
      Text(String(cleanTitle(source.title).prefix(1)))
        .font(.system(size: size * 0.4, weight: .semibold))
        .foregroundStyle(palette.ink)
    }
  }

  private func requestOrientation(_ mask: UIInterfaceOrientationMask) {
    guard
      let scene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
    else { return }
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
  }

  private func togglePlayPause() {
    wakeHud()
    model.setPaused(!model.isPaused)
  }

  private func submit() {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if let source = try? Source.parse(trimmed) {
      error = ""
      input = ""
      anchorHits = []
      model.play(source)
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

  private func isTelevision(_ source: Source) -> Bool {
    source.id.hasPrefix("iptv:") || source.id.hasPrefix("https://tv.cctv.com/")
      || !source.lines.isEmpty
  }

  private func platformName(_ source: Source) -> String {
    if source.id.hasPrefix("https://live.bilibili.com/") { return "Bilibili" }
    if source.id.hasPrefix("https://www.huya.com/") { return "虎牙" }
    if source.id.hasPrefix("https://www.douyu.com/") { return "斗鱼" }
    if source.id.contains("douyin.com/") { return "抖音" }
    if source.id.hasPrefix("https://www.twitch.tv/") { return "Twitch" }
    if source.id.hasPrefix("https://tv.cctv.com/") { return "央视" }
    return "电视频道"
  }

  private func cleanTitle(_ raw: String) -> String {
    let suffixes = [" · 哔哩哔哩", " · Bilibili", " · 虎牙", " · 斗鱼", " · 抖音", " · Twitch", " · CN"]
    var result = raw
    for suffix in suffixes where result.hasSuffix(suffix) {
      result.removeLast(suffix.count)
      break
    }
    return result.replacingOccurrences(of: " · ", with: " ").trimmingCharacters(in: .whitespaces)
  }

  private func cleanQualityLabel(_ raw: String) -> String {
    let base = raw.components(separatedBy: "·").first?.trimmingCharacters(in: .whitespaces) ?? raw
    return base.isEmpty ? "自动" : base
  }

  private func humanizeMessage(_ raw: String) -> String {
    if raw.contains("status 403") || raw.localizedCaseInsensitiveContains("forbidden") {
      return "该频道暂时拒绝访问，可能需要地区或权限"
    }
    if raw.contains("status 404") || raw.localizedCaseInsensitiveContains("not found") {
      return "未找到可用播放流，频道可能已失效"
    }
    if raw.localizedCaseInsensitiveContains("timeout") || raw.localizedCaseInsensitiveContains("timed out") {
      return "连接超时，源站响应过慢"
    }
    if raw.localizedCaseInsensitiveContains("network") || raw.contains("status 0") {
      return "当前网络或源站暂时无法连接"
    }
    return raw
  }
}

private struct SlimVolumeSlider: View {
  @Binding var value: Float

  var body: some View {
    GeometryReader { geo in
      let fraction = CGFloat(min(1, max(0, value)))
      let trackW = max(1, geo.size.width - 12)
      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.white.opacity(0.24))
          .frame(height: 3)
        Capsule()
          .fill(Color.white)
          .frame(width: max(3, trackW * fraction), height: 3)
        Circle()
          .fill(Color.white)
          .frame(width: 11, height: 11)
          .offset(x: trackW * fraction)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { drag in
            let next = Float(min(1, max(0, (drag.location.x - 6) / trackW)))
            value = next
          }
      )
    }
    .accessibilityLabel("音量")
  }
}

private struct OrbitalRing: View {
  let active: Bool
  let color: Color
  @State private var spinning = false

  var body: some View {
    ZStack {
      Circle()
        .stroke(Color.white.opacity(0.1), lineWidth: 2)
      if active {
        Circle()
          .trim(from: 0, to: 0.34)
          .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
          .rotationEffect(.degrees(spinning ? 360 : 0))
          .onAppear {
            withAnimation(.linear(duration: 1.05).repeatForever(autoreverses: false)) {
              spinning = true
            }
          }
      } else {
        Circle()
          .stroke(color, lineWidth: 2)
      }
    }
  }
}

private struct DrawerMotion: AnimatableModifier {
  var animatableData: CGFloat
  let hidden: CGSize
  func body(content: Content) -> some View {
    let travel = 1 - animatableData
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-traceDrawer") {
        let record = "\(animatableData) \(hidden.width * travel) \(hidden.height * travel)\n"
        let url = URL.documentsDirectory.appending(path: "drawer.txt")
        if let file = try? FileHandle(forWritingTo: url) {
          defer { try? file.close() }
          _ = try? file.seekToEnd()
          try? file.write(contentsOf: Data(record.utf8))
        } else {
          try? record.write(to: url, atomically: true, encoding: .utf8)
        }
      }
    #endif
    return content.offset(x: hidden.width * travel, y: hidden.height * travel)
      .opacity(animatableData)
  }
}
