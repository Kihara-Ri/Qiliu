import SwiftUI

/// 收藏页：分「现在能看 / 暂时查不到状态 / 未开播」。一个直播间的状态都还没查到时，
/// 分组只是猜测，先按收藏顺序平铺。每组内部保持收藏顺序，播放不会改变位置。
/// 可见的行每 90 秒查一次开播状态，列表收起（active 为 false）时停止。
struct FavoriteList: View {
  @EnvironmentObject var model: Playback
  @Environment(\.accessibilityReduceMotion) var reduced
  let active: Bool
  let onPlay: (Source) -> Void

  var body: some View {
    let favorites = model.favorites
    let groups = favorites.map { FavoriteGroup.of($0, in: model) }
    let known = zip(favorites, groups).contains { !$0.0.isTelevision && $0.1 != .unknown }
    let layoutKey = known ? zip(favorites, groups).map { "\($0.0.id)|\($0.1)" } : favorites.map(\.id)
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 2) {
        if known {
          section("现在能看", zip(favorites, groups).filter { $0.1 == .live }.map { $0.0 })
          section("暂时查不到状态", zip(favorites, groups).filter { $0.1 == .unknown }.map { $0.0 })
          section("未开播", zip(favorites, groups).filter { $0.1 == .offline }.map { $0.0 })
        } else {
          ForEach(favorites) { item in
            row(item)
          }
        }
      }
      .animation(reduced ? nil : .smooth(duration: 0.3), value: layoutKey)
    }
    .scrollDismissesKeyboard(.immediately)
  }

  @ViewBuilder
  private func section(_ title: String, _ items: [Source]) -> some View {
    if !items.isEmpty {
      Text(title)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 2)
      ForEach(items) { item in
        row(item)
      }
    }
  }

  private func row(_ item: Source) -> some View {
    SourceRow(source: item, status: model.statuses[item.id]) { onPlay(item) }
      .task(id: active) {
        while active && !Task.isCancelled {
          await model.refreshFavorite(item)
          do { try await Task.sleep(for: .seconds(90)) } catch { return }
        }
      }
  }
}
