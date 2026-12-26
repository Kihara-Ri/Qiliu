import SwiftUI

/// 横屏与 iPad 的底部玻璃控制条。地方够，线路、播放数据和重连单独放按钮。
struct CinemaControlBar: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  let current: Source
  let statsOpen: Bool
  let showsVolumeSlider: Bool
  let actions: PlaybackActions
  /// 仅 iPhone 横屏：退出全屏回到竖屏。
  var onExitFullscreen: (() -> Void)? = nil

  var body: some View {
    HStack(spacing: 4) {
      ControlIconButton(
        systemName: model.isPaused ? "play.fill" : "pause.fill",
        label: model.isPaused ? "继续播放" : "暂停",
        iconSize: 18, action: actions.togglePlay)
      ControlIconButton(
        systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
        label: model.muted ? "取消静音" : "静音",
        action: actions.toggleMute)

      if showsVolumeSlider {
        SlimVolumeSlider(value: $model.volume)
          .frame(width: 86, height: 44)
          .padding(.trailing, 4)
      }
      if !model.options.isEmpty {
        QualityMenu(current: current)
      }
      if model.lines.count > 1 {
        LineMenu(current: current)
      }
      if model.hasDetails {
        ControlIconButton(
          systemName: "waveform.path.ecg", label: "播放数据",
          highlighted: statsOpen, action: actions.toggleStats)
      }
      if model.compatibilityAvailable && TVDirectoryCatalog.isTV(current) {
        ControlIconButton(systemName: "film.stack", label: model.activeEngine == .compatibility ? "切换 AVPlayer" : "切换兼容内核",
          highlighted: model.activeEngine == .compatibility, action: { model.switchPlaybackEngine() })
      }
      if let official = TVCCTVOfficialChannel.forSource(current) {
        ControlIconButton(systemName: "play.rectangle", label: "切换官方播放器",
          action: { model.openOfficialTV(official) })
      }
      ControlIconButton(
        systemName: "stethoscope", label: "线路诊断",
        iconSize: 15, action: { model.diagnosticsOpen = true })
      ControlIconButton(
        systemName: "arrow.clockwise", label: "重连",
        iconSize: 15, weight: .medium, action: actions.reconnect)
      if let onExitFullscreen {
        ControlIconButton(
          systemName: "arrow.down.right.and.arrow.up.left", label: "退出全屏",
          iconSize: 15, weight: .medium, action: onExitFullscreen)
      }
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(.ultraThinMaterial, in: Capsule())
    .overlay(Capsule().stroke(palette.line, lineWidth: 1))
    .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
  }
}
