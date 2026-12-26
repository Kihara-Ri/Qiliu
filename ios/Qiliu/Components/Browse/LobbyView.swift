import SwiftUI

/// 横屏与 iPad 没有播放源时的首页：居中的搜索框，加最多 4 个快捷入口。
/// 快捷入口优先列收藏里现在能看的，没有就列电视频道（与桌面首页一致）。
struct LobbyView: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  @Binding var input: String
  @Binding var error: String
  @Binding var channels: [Source]
  var focus: FocusState<Bool>.Binding
  let anchorHits: [AnchorHit]
  let anchorFailures: [String]
  let searchingAnchors: Bool
  let onRetrySearch: () -> Void
  let onSubmit: () -> Void
  let onPlay: (Source) -> Void
  let onPlayHit: (Source) -> Void
  /// 「全部收藏 / 全部频道」：打开选台面板的对应页（0 收藏、1 电视）。
  let onShowAll: (Int) -> Void

  var body: some View {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let watchable = model.favorites.filter { FavoriteGroup.of($0, in: model) == .live }
    let quickItems = watchable.isEmpty ? Array(Source.tv.prefix(4)) : Array(watchable.prefix(4))
    let quickTitle =
      !watchable.isEmpty
      ? "收藏里现在能看的" : model.favorites.isEmpty ? "或者先看看电视" : "收藏暂时都没开播，先看看电视"

    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Text("想看什么？")
          .font(.system(size: 26, weight: .semibold))
          .foregroundStyle(palette.ink)

        SearchField(
          text: $input, focus: focus, density: .roomy, onSubmit: onSubmit, onReset: { error = "" })

        if !trimmed.isEmpty {
          if let parsed = try? Source.parse(input) {
            ParsedSourceCard(source: parsed, density: .roomy, onPlay: onSubmit)
          } else if !error.isEmpty {
            Text(error).font(.footnote).foregroundStyle(palette.danger)
          } else {
            if !OfficialTVEntry.search(trimmed).isEmpty { TVSearchSection(channels: $channels, query: trimmed, onPlay: onPlay) }
            AnchorResults(hits: anchorHits, failures: anchorFailures, searching: searchingAnchors, limit: 6, onRetry: onRetrySearch, onPlay: onPlayHit)
            if OfficialTVEntry.search(trimmed).isEmpty { TVSearchSection(channels: $channels, query: trimmed, onPlay: onPlay) }
          }
        }

        if trimmed.isEmpty {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(quickTitle)
              .font(.footnote)
              .foregroundStyle(.secondary)
              .contentTransition(.opacity)
            Spacer()
            Button(model.favorites.isEmpty ? "全部频道" : "全部收藏") {
              onShowAll(model.favorites.isEmpty ? 1 : 0)
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
          }
          .padding(.horizontal, 4)

          VStack(spacing: 4) {
            ForEach(quickItems) { item in
              SourceRow(source: item, status: model.statuses[item.id], compact: true) { onPlay(item) }
                .transition(.opacity)
            }
          }
        }
        .animation(reduced ? nil : .smooth(duration: 0.3), value: quickItems.map(\.id))
        }
      }
      .frame(maxWidth: 500, alignment: .leading)
      .padding(.horizontal, 24)
      .padding(.top, 76)
      .padding(.bottom, 32)
      .frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.immediately)
    .task {
      // 首页不挂载收藏列表，这里补查一次还没有状态的收藏，快捷入口才能按开播筛选。
      for item in model.favorites where model.statuses[item.id] == nil {
        if Task.isCancelled { return }
        await model.refreshFavorite(item)
      }
    }
  }
}
