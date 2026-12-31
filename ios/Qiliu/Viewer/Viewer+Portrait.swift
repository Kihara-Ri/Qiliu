import SwiftUI

/// 竖屏 iPhone：顶部 16:9 画面（主播信息和按钮叠在画面上，随控制条淡出），下方是选台页。
/// 上拉时画面缩成顶部迷你播放条，下拖或点迷你条恢复。
extension Viewer {
  func phonePortraitLayout(geo: GeometryProxy) -> some View {
    let videoHeight = geo.size.width * 9 / 16
    let travel = videoHeight - PlayerCollapse.barHeight
    return VStack(spacing: 0) {
      if let current = model.current {
        ZStack(alignment: .top) {
          portraitStage(current: current)
            .frame(width: geo.size.width, height: videoHeight)
            .opacity(collapse.stageOpacity)
            .allowsHitTesting(collapse.progress < 0.1)
            .accessibilityHidden(collapse.isCollapsed)
          if collapse.progress > 0 {
            MiniPlayerBar(
              current: current, onRestore: { restorePlayer() }, onTogglePlay: { togglePlayPause() }
            )
            .modifier(CollapseDrag(collapse: $collapse, travel: travel))
            .opacity(collapse.barOpacity)
            .allowsHitTesting(collapse.isCollapsed)
            .accessibilityHidden(!collapse.isCollapsed)
          }
        }
        .frame(width: geo.size.width, height: collapse.stageHeight(full: videoHeight), alignment: .top)
        .clipped()

        VStack(spacing: 0) {
          PickerGrabber(collapse: $collapse, travel: travel)
          channelBrowser(mounted: !settingsOpen && !danmakuOpen, unified: true)
            // 在列表上向上划也展开；列表照常滚动。
            .simultaneousGesture(
              DragGesture(minimumDistance: 24).onEnded { value in
                let move = value.translation
                if !collapse.isCollapsed && move.height < -60 && abs(move.height) > abs(move.width) * 1.5 {
                  withAnimation(CollapseDrag.animation(reduced: reduced)) { collapse.set(collapsed: true) }
                }
              })
        }
        .modifier(PortraitPickerStyle(palette: palette))
        // 竖屏画面小，弹幕放在画面下方盖住选台页，画面和控制条都不受遮挡。
        .overlay {
          if danmakuOpen {
            DanmakuPanel(feed: danmaku, onClose: { toggleDanmaku() })
              .background(palette.ground)
              .transition(.move(edge: .bottom).combined(with: .opacity))
          }
        }
      } else {
        HStack {
          Text("想看什么？")
            .font(.system(size: 24, weight: .semibold))
            .foregroundStyle(palette.ink)
          Spacer()
          CircleIconButton(systemName: "gearshape.fill", label: "打开设置") {
            revealSettings(true)
          }
          .accessibilityIdentifier("gear")
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 8)

        channelBrowser(mounted: !settingsOpen, unified: true)
          .modifier(PortraitPickerStyle(palette: palette))
      }
    }
    .allowsHitTesting(!settingsOpen)
    .accessibilityHidden(settingsOpen)
  }

  /// 画面区：点一下唤出或收起信息和控制条；连接中和失败时信息一直显示。
  private func portraitStage(current: Source) -> some View {
    let visible = !idle || model.isPaused || !model.message.isEmpty || statsOpen || voiceOver
    return ZStack(alignment: .top) {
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
        PlaybackNotice(compact: true)
          .padding(.top, 44)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .modifier(PlaybackCover())
      }

      VStack(spacing: 0) {
        NowPlayingHeader(current: current, onOpenSettings: { revealSettings(true) })
          .environment(\.quietMarks, true)
          .padding(.horizontal, 10)
          .padding(.top, 6)
          .padding(.bottom, 12)
          .background(
            LinearGradient(colors: [Color.black.opacity(0.66), Color.clear], startPoint: .top, endPoint: .bottom)
              .allowsHitTesting(false))

        if statsOpen && model.hasDetails && model.message.isEmpty {
          HStack {
            StatsCard()
            Spacer()
          }
          .padding(.horizontal, 10)
          .transition(.opacity)
        }
        Spacer(minLength: 0)

        if model.message.isEmpty {
          PortraitControlBar(
            current: current, statsOpen: statsOpen, actions: playbackActions,
            onFullscreen: { requestOrientation(.landscapeRight) }
          )
          .padding(.horizontal, 10)
          .padding(.bottom, 8)
          .background(
            LinearGradient(colors: [Color.clear, Color.black.opacity(0.68)], startPoint: .top, endPoint: .bottom)
              .allowsHitTesting(false))
        }
      }
      .opacity(visible ? 1 : 0)
      .animation(reduced ? nil : .easeOut(duration: 0.2), value: visible)
      .allowsHitTesting(visible)
    }
  }
}

/// 选台页的底色与着色：按钮默认用文字色，强调色只给正在看的那一项。
private struct PortraitPickerStyle: ViewModifier {
  let palette: QiliuPalette

  func body(content: Content) -> some View {
    content
      .environment(\.quietMarks, true)
      .tint(palette.ink)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(palette.ground)
  }
}
