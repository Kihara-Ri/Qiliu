import SwiftUI

/// 叠在画面左上角的当前直播信息：头像、标题、状态、开播提醒和收藏，文字带阴影。
/// 竖屏另带设置按钮，并撑满画面宽度；和控制条一起淡出。
struct NowPlayingHeader: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.quietMarks) var quiet
  let current: Source
  var onOpenSettings: (() -> Void)? = nil

  private var isSaved: Bool { model.favorites.contains { $0.id == current.id } }

  private var statusText: String {
    if !model.message.isEmpty { return model.failureLabel ?? "正在连接" }
    return model.isPaused ? "已暂停" : "正在看"
  }

  private var isWatching: Bool { model.message.isEmpty && !model.isPaused }

  var body: some View {
    HStack(spacing: 10) {
      SourceAvatar(source: current, size: 38, round: true)
      VStack(alignment: .leading, spacing: 2) {
        Text(model.headline.isEmpty ? current.displayTitle : model.headline)
          .font(.system(size: 15.5, weight: .semibold))
          .foregroundStyle(palette.ink)
          .lineLimit(1)
          .shadow(color: .black.opacity(0.55), radius: 4, y: 1)
        HStack(spacing: 8) {
          Text(statusText)
            .foregroundStyle(isWatching ? palette.accent : .secondary)
          // 有直播标题时这里写主播；竖屏放不下就省掉平台名。
          ViewThatFits(in: .horizontal) {
            if !model.headline.isEmpty {
              Text(current.displayTitle + " · " + current.platformName)
              Text(current.displayTitle)
            } else {
              Text(current.platformName)
            }
          }
          .foregroundStyle(palette.ink.opacity(0.75))
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
      }
      if onOpenSettings != nil {
        Spacer(minLength: 4)
      }
      LiveAlertBell(source: current)
      if !TVCustomSources.isCustom(current) {
        Button {
          model.toggle(current)
        } label: {
          Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
            .font(.system(size: 16))
            .foregroundStyle(isSaved && !quiet ? palette.accent : palette.ink.opacity(0.92))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 40, height: 40)
        }
        .accessibilityLabel(isSaved ? "取消收藏" : "收藏当前直播")
      }
      if let onOpenSettings {
        ControlIconButton(systemName: "gearshape.fill", label: "打开设置", size: 40, iconSize: 17, action: onOpenSettings)
          .accessibilityIdentifier("gear")
      }
    }
  }
}
