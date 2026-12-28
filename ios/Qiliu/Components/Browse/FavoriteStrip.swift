import SwiftUI

/// 收藏的主播排成一排头像：正在看和开播的在前，未开播的在后，组内保持收藏顺序。
/// 电视频道不在这里，它们在下面的台标宫格里。
struct FavoriteStrip: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  let active: Bool
  let onPlay: (Source) -> Void
  let onShowAll: () -> Void

  private var streamers: [Source] {
    let list = model.favorites.filter { !$0.isTelevision }
    return [FavoriteGroup.live, .unknown, .offline].flatMap { group in
      list.filter { FavoriteGroup.of($0, in: model) == group }
    }
  }

  var body: some View {
    let items = streamers
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text("收藏").font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
        Spacer()
        Button(action: onShowAll) {
          HStack(spacing: 3) {
            Text("全部")
            Image(systemName: "chevron.right")
          }
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.muted)
            .frame(minWidth: 44, minHeight: 32, alignment: .trailing)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全部收藏")
        .accessibilityIdentifier("allFavorites")
      }
      .padding(.horizontal, 4)

      if items.isEmpty {
        Text("收藏主播后，会在这里看到谁开播了。")
          .font(.caption).foregroundStyle(palette.muted).padding(.horizontal, 4)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(alignment: .top, spacing: 8) {
            ForEach(items) { avatar($0) }
          }
          .animation(reduced ? nil : .smooth(duration: 0.3), value: items.map(\.id))
        }
        .frame(height: 82)
      }
    }
  }

  private func state(_ source: Source) -> (LiveRingAvatar.State, String) {
    if source.id == model.current?.id { return (.watching, "正在看") }
    switch model.statuses[source.id] {
    case "直播中": return (.live, "直播中")
    case "未开播": return (.offline, "未开播")
    case let other?: return (.idle, other)
    case nil: return (.idle, "状态未知")
    }
  }

  private func avatar(_ source: Source) -> some View {
    let (ring, text) = state(source)
    return Button {
      onPlay(source)
    } label: {
      VStack(spacing: 4) {
        LiveRingAvatar(source: source, state: ring)
        Text(source.displayTitle)
          .font(.caption2)
          .foregroundStyle(ring == .watching ? palette.accent : ring == .offline ? palette.muted : palette.ink)
          .lineLimit(1)
      }
      .frame(width: 64)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .modifier(SourceQuickActions(source: source))
    .modifier(FavoriteStatusRefresh(source: source, active: active))
    .accessibilityLabel(source.displayTitle)
    .accessibilityValue(text)
  }
}
