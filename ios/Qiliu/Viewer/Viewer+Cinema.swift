import SwiftUI

/// iPhone 横屏与 iPad：画面铺满，标题和控制条浮在画面上，选台面板从右侧滑入。
extension Viewer {
  func cinemaLayout(geo: GeometryProxy, isPad: Bool) -> some View {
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
        lobby
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .allowsHitTesting(!listOpen && !settingsOpen)
          .accessibilityHidden(listOpen || settingsOpen)
      } else if !model.message.isEmpty {
        PlaybackNotice(compact: false, onBrowse: { revealList(true) })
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
            NowPlayingHeader(current: current, style: .overlay)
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
            StatsCard()
              .transition(.opacity.combined(with: .move(edge: .bottom)))
          }
          CinemaControlBar(
            current: current, statsOpen: statsOpen, showsVolumeSlider: isPad && geo.size.width >= 520,
            actions: playbackActions,
            onExitFullscreen: isPad ? nil : { requestOrientation(.portrait) })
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
          CircleIconButton(
            systemName: "line.3.horizontal", label: listOpen ? "收起列表" : "打开列表",
            style: .glass, iconSize: 17, weight: .semibold
          ) {
            if !moving { revealList(!listOpen) }
          }
          .keyboardShortcut("i", modifiers: editing ? [.command, .shift] : [])
          .accessibilityIdentifier("list")

          CircleIconButton(
            systemName: "gearshape.fill", label: settingsOpen ? "关闭设置" : "打开设置",
            style: .glass, rotation: settingsOpen ? 90 : 0
          ) {
            if !moving { revealSettings(!settingsOpen) }
          }
          .keyboardShortcut(",", modifiers: editing ? [.command, .shift] : [])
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
}
