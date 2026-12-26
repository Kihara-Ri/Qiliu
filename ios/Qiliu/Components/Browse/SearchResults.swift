import SwiftUI

/// Keyword results are shown only for actual input. TV search covers the whole
/// catalog and exposes official entrypoints independently of native media.
struct SearchResults: View {
  @EnvironmentObject var model: Playback
  let query: String
  let hits: [AnchorHit]
  let failures: [String]
  let searching: Bool
  @Binding var channels: [Source]
  let preferTelevision: Bool
  let onRetry: () -> Void
  let onPlay: (Source) -> Void
  let onPlayHit: (Source) -> Void

  private func matches(_ source: Source) -> Bool {
    !TVDirectoryCatalog.isTV(source) &&
      (source.title.localizedCaseInsensitiveContains(query) || source.id.localizedCaseInsensitiveContains(query))
  }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 14) {
        let tvFirst = preferTelevision || !OfficialTVEntry.search(query).isEmpty
        if tvFirst { television }
        AnchorResults(hits: hits, failures: failures, searching: searching, onRetry: onRetry, onPlay: onPlayHit)
        section("收藏", model.favorites.filter(matches))
        if !tvFirst { television }
      }
    }
    .scrollDismissesKeyboard(.immediately)
  }

  private var television: some View {
    TVSearchSection(channels: $channels, query: query, onPlay: onPlay)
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
