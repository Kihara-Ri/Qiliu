import SwiftUI

/// 关键词搜索的结果：主播、匹配的收藏、匹配的电视频道（最多 20 个）。
struct SearchResults: View {
  @EnvironmentObject var model: Playback
  let query: String
  let hits: [AnchorHit]
  let failures: [String]
  let searching: Bool
  let channels: [Source]
  let onRetry: () -> Void
  let onPlay: (Source) -> Void
  let onPlayHit: (Source) -> Void

  private func matches(_ source: Source) -> Bool {
    source.title.localizedCaseInsensitiveContains(query) || source.id.localizedCaseInsensitiveContains(query)
  }

  var body: some View {
    let favorites = model.favorites.filter(matches)
    let tv = Array((Source.tv + channels).filter(matches).prefix(20))
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        AnchorResults(hits: hits, failures: failures, searching: searching, onRetry: onRetry, onPlay: onPlayHit)
        section("收藏", favorites)
        section("电视频道", tv)
      }
    }
    .scrollDismissesKeyboard(.immediately)
  }

  @ViewBuilder
  private func section(_ title: String, _ items: [Source]) -> some View {
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: 4) {
        Text(title)
          .font(.caption)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
        ForEach(items) { item in
          SourceRow(source: item, status: model.statuses[item.id]) { onPlay(item) }
        }
      }
    }
  }
}
