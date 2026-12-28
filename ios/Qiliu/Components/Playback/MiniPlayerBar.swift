import SwiftUI

/// 列表展开后的顶部迷你播放条。左侧留空给缩小后的画面（画面层在根视图里，不重建），
/// 点画面或标题、或向下拖，恢复完整画面。
struct MiniPlayerBar: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  let current: Source
  let onRestore: () -> Void
  let onTogglePlay: () -> Void

  private var status: String {
    if !model.message.isEmpty { return model.failed ? "连接失败" : "正在连接" }
    return model.isPaused ? "已暂停" : "正在看"
  }

  var body: some View {
    HStack(spacing: 8) {
      Button(action: onRestore) {
        HStack(spacing: 10) {
          Color.clear.frame(width: PlayerCollapse.thumbnailOrigin.x + PlayerCollapse.thumbnailWidth)
          VStack(alignment: .leading, spacing: 2) {
            Text(current.displayTitle)
              .font(.system(size: 14.5, weight: .semibold))
              .foregroundStyle(palette.ink)
              .lineLimit(1)
            Text(status)
              .font(.system(size: 12))
              .foregroundStyle(model.message.isEmpty && !model.isPaused ? palette.accent : palette.muted)
          }
          Spacer(minLength: 4)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("恢复画面，" + current.displayTitle)
      .accessibilityIdentifier("miniPlayer")

      ControlIconButton(
        systemName: model.isPaused ? "play.fill" : "pause.fill",
        label: model.isPaused ? "继续播放" : "暂停",
        size: 44, iconSize: 17, action: onTogglePlay)
    }
    .padding(.trailing, 8)
    .frame(height: PlayerCollapse.barHeight)
    .overlay(alignment: .bottom) { Rectangle().fill(palette.line).frame(height: 1) }
  }
}
