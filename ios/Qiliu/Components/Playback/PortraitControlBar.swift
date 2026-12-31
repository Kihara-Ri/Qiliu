import SwiftUI

/// 竖屏画面底部的控制条。375 pt 宽也放得下：只留暂停、静音、画质和全屏，
/// 其余操作在 PlaybackExtrasMenu 里。
struct PortraitControlBar: View {
  @EnvironmentObject var model: Playback
  let current: Source
  let statsOpen: Bool
  let actions: PlaybackActions
  let onFullscreen: () -> Void

  var body: some View {
    HStack(spacing: 4) {
      ControlIconButton(
        systemName: model.isPaused ? "play.fill" : "pause.fill",
        label: model.isPaused ? "继续播放" : "暂停",
        size: 42, iconSize: 18, action: actions.togglePlay)
      ControlIconButton(
        systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
        label: model.muted ? "取消静音" : "静音",
        size: 42, action: actions.toggleMute)

      Spacer(minLength: 4)

      if let toggleDanmaku = actions.toggleDanmaku {
        ControlIconButton(
          systemName: actions.danmakuOpen ? "text.bubble.fill" : "text.bubble", label: "弹幕记录",
          size: 42, highlighted: actions.danmakuOpen, action: toggleDanmaku)
          .accessibilityIdentifier("danmaku")
      }
      if !model.options.isEmpty {
        QualityMenu(current: current, fontSize: 13.5, height: 36)
      }
      PlaybackExtrasMenu(current: current, statsOpen: statsOpen, actions: actions)
      ControlIconButton(
        systemName: "arrow.up.left.and.arrow.down.right",
        label: "横屏全屏",
        size: 42, iconSize: 15, weight: .medium, action: onFullscreen)
    }
  }
}
