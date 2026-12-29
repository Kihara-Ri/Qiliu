import SwiftUI

/// 收藏、电视频道和主播搜索结果共用的一行：点行播放，右侧书签收藏或取消。
/// 正在看的一行用 accentSoft 底色并带波形；「直播中」用开播绿。
struct SourceRow: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.quietMarks) var quiet
  let source: Source
  /// 开播状态文字，如「直播中」「未开播」「回放」。
  var status: String? = nil
  /// 搜索结果里的直播分类。
  var category = ""
  var compact = false
  let onPlay: () -> Void

  private var isSaved: Bool { model.favorites.contains { $0.id == source.id } }
  private var isCurrent: Bool { model.current?.id == source.id }

  var body: some View {
    let down = model.unavailability(source)
    HStack(spacing: 10) {
      Button(action: onPlay) {
        HStack(spacing: 11) {
          SourceAvatar(source: source, size: 38)
            .unavailableStyle(down != nil)
          VStack(alignment: .leading, spacing: 2) {
            Text(source.displayTitle)
              .font(.system(size: 15, weight: isCurrent ? .semibold : .regular))
              .foregroundStyle(down == nil ? Color.primary : palette.muted)
              .lineLimit(1)
            HStack(spacing: 8) {
              Text(source.platformName)
                .foregroundStyle(.secondary)
              if let down {
                Label(down.label, systemImage: "exclamationmark.circle")
                  .labelStyle(.titleAndIcon)
                  .foregroundStyle(.secondary)
              } else if let status {
                Text(status)
                  .foregroundStyle(status == "直播中" ? palette.live : .secondary)
              }
              if !category.isEmpty {
                Text(category)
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
              .foregroundStyle(palette.accent)
          }
        }
        .frame(maxWidth: .infinity, minHeight: compact ? 52 : 56, alignment: .leading)
        .contentShape(Rectangle())
      }
      .accessibilityLabel(source.displayTitle)
      .accessibilityValue(down.map { "无法播放，" + $0.label } ?? "")

      LiveAlertBell(source: source)

      if !TVCustomSources.isCustom(source) {
      Button {
        model.toggle(source)
      } label: {
        Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
          .font(.system(size: 15))
          .foregroundStyle(isSaved ? (quiet ? palette.ink : palette.accent) : .secondary)
          .contentTransition(.symbolEffect(.replace))
          .frame(width: 44, height: 44)
      }
      .accessibilityLabel(isSaved ? "取消收藏" : "收藏频道")
      }
    }
    .padding(.horizontal, 8)
    .background(
      isCurrent ? palette.accentSoft : Color.clear,
      in: RoundedRectangle(cornerRadius: 10)
    )
  }
}

extension View {
  /// 放不了的频道：台标去色并压暗，仍可点开看原因或重试。
  func unavailableStyle(_ down: Bool) -> some View {
    grayscale(down ? 1 : 0).opacity(down ? 0.45 : 1)
  }
}
