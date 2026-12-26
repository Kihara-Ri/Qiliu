import SwiftUI

/// 竖屏控制条的「⋯」菜单：线路、播放数据、重新连接这些偶尔才用的操作。
struct PlaybackExtrasMenu: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  let current: Source
  let statsOpen: Bool
  let actions: PlaybackActions
  var size: CGFloat = 42

  var body: some View {
    Menu {
      if model.lines.count > 1 {
        Menu {
          LineMenuItems(current: current)
        } label: {
          Label("线路 \(model.index + 1)", systemImage: "arrow.triangle.branch")
        }
      }
      if model.hasDetails {
        Button {
          actions.toggleStats()
        } label: {
          Label(statsOpen ? "隐藏播放数据" : "显示播放数据", systemImage: "waveform.path.ecg")
        }
      }
      if model.compatibilityAvailable && TVDirectoryCatalog.isTV(current) {
        Button { model.switchPlaybackEngine() } label: {
          Label(model.activeEngine == .compatibility ? "切换 AVPlayer" : "切换兼容内核", systemImage: "film.stack")
        }
      }
      if let official = TVCCTVOfficialChannel.forSource(current) {
        Button { model.openOfficialTV(official) } label: {
          Label("切换官方播放器", systemImage: "play.rectangle")
        }
      }
      Button { model.diagnosticsOpen = true } label: {
        Label("线路诊断", systemImage: "stethoscope")
      }
      Button {
        actions.reconnect()
      } label: {
        Label("重新连接", systemImage: "arrow.clockwise")
      }
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(statsOpen ? palette.accent : palette.ink)
        .frame(width: size, height: size)
    }
    .accessibilityLabel("更多播放选项")
    .accessibilityIdentifier("more")
  }
}
