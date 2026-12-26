import SwiftUI

/// 当前直播的头像、标题、状态和收藏按钮。
/// - docked：竖屏画面下方的信息栏，带设置按钮和底色。
/// - overlay：横屏与 iPad 叠在画面左上角，文字带阴影。
struct NowPlayingHeader: View {
  enum Style {
    case docked, overlay
  }

  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  let current: Source
  let style: Style
  var onOpenSettings: (() -> Void)? = nil

  private var isSaved: Bool { model.favorites.contains { $0.id == current.id } }

  private var statusText: String {
    if !model.message.isEmpty { return model.failed ? "连接失败" : "正在连接" }
    return model.isPaused ? "已暂停" : "正在看"
  }

  private var isWatching: Bool { model.message.isEmpty && !model.isPaused }

  var body: some View {
    let docked = style == .docked
    let content = HStack(spacing: docked ? 12 : 10) {
      SourceAvatar(source: current, size: docked ? 40 : 38)
      VStack(alignment: .leading, spacing: 2) {
        Text(current.displayTitle)
          .font(.system(size: 15.5, weight: .semibold))
          .foregroundStyle(palette.ink)
          .lineLimit(1)
          .shadow(color: .black.opacity(docked ? 0 : 0.55), radius: 4, y: 1)
        HStack(spacing: 8) {
          Text(statusText)
            .foregroundStyle(isWatching ? palette.accent : .secondary)
          Text(current.platformName)
            .foregroundStyle(docked ? palette.muted : palette.ink.opacity(0.75))
          if model.activeEngine == .compatibility {
            Text("兼容内核").foregroundStyle(palette.muted)
          }
        }
        .font(.system(size: 12.5))
        .lineLimit(1)
        .shadow(color: .black.opacity(docked ? 0 : 0.55), radius: 3, y: 1)
      }
      if docked {
        Spacer(minLength: 4)
      }
      LiveAlertBell(source: current)
      if !TVCustomSources.isCustom(current) {
      Button {
        model.toggle(current)
      } label: {
        Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
          .font(.system(size: docked ? 17 : 16))
          .foregroundStyle(isSaved ? palette.accent : palette.ink.opacity(0.88))
          .contentTransition(.symbolEffect(.replace))
          .frame(width: docked ? 44 : 40, height: docked ? 44 : 40)
      }
      .accessibilityLabel(isSaved ? "取消收藏" : "收藏当前直播")
      }

      if docked, let onOpenSettings {
        CircleIconButton(systemName: "gearshape.fill", label: "打开设置", iconSize: 17, action: onOpenSettings)
          .accessibilityIdentifier("gear")
      }
    }

    if docked {
      content
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.panel)
        .overlay(alignment: .bottom) {
          Rectangle().fill(palette.line).frame(height: 1)
        }
    } else {
      content
    }
  }
}
