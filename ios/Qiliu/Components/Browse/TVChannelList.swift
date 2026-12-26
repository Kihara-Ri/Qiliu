import SwiftUI

/// 电视页：央视加 iptv-org 目录，带地区、语言、分类筛选。目录只加载一次，失败可重试。
struct TVChannelList: View {
  @Binding var channels: [Source]
  @Binding var filters: ChannelFilters
  let onPlay: (Source) -> Void
  @State var loadError = ""
  @State var attempt = 0

  var body: some View {
    VStack(spacing: 12) {
      if !channels.isEmpty {
        HStack(spacing: 8) {
          ChannelFilterMenu(kind: .country, values: channels.compactMap(\.country), selection: $filters.country)
          ChannelFilterMenu(
            kind: .language, values: channels.flatMap { $0.languages ?? [] }, selection: $filters.language)
          ChannelFilterMenu(
            kind: .category, values: channels.flatMap { $0.categories ?? [] }, selection: $filters.category)
          Spacer()
          if !filters.isEmpty {
            Button("重置") { filters = ChannelFilters() }
              .font(.caption)
          }
        }
        .font(.subheadline)
      } else if loadError.isEmpty {
        ProgressView("加载电视频道目录…")
          .font(.footnote)
          .padding(.vertical, 8)
      } else {
        Button("目录加载失败，点此重试") { attempt += 1 }
          .font(.footnote)
      }

      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach((Source.tv + channels).filter(filters.matches)) { item in
            SourceRow(source: item) { onPlay(item) }
          }
        }
      }
      .scrollDismissesKeyboard(.immediately)
    }
    .task(id: attempt) {
      guard channels.isEmpty else { return }
      loadError = ""
      do {
        channels = try await Directory.load()
      } catch {
        if !Task.isCancelled { loadError = error.localizedDescription }
      }
    }
  }
}
