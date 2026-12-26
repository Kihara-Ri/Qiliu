import SwiftUI

/// 竖屏 iPhone：顶部 16:9 画面，下方信息栏和常驻的选台面板。
extension Viewer {
  func phonePortraitLayout(geo: GeometryProxy) -> some View {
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
            PlaybackNotice(compact: true)
          } else {
            VStack(spacing: 0) {
              if statsOpen && model.hasDetails {
                HStack {
                  StatsCard()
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

                PortraitControlBar(
                  current: current, statsOpen: statsOpen, actions: playbackActions,
                  onFullscreen: { requestOrientation(.landscapeRight) })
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
        NowPlayingHeader(current: current, style: .docked, onOpenSettings: { revealSettings(true) })
      } else {
        // Clean header when idle in portrait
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
      }

      // Always-visible channel browser below video (Search/Paste + Favorites/TV)
      channelBrowser(mounted: !settingsOpen)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.ground)
    }
    .allowsHitTesting(!settingsOpen)
    .accessibilityHidden(settingsOpen)
  }
}
