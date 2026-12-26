import SwiftUI

/// 电视页：央视加 iptv-org 目录，带地区、语言、分类筛选。目录只加载一次，失败可重试。
struct TVChannelList: View {
  @Environment(\.qiliuPalette) var palette
  @Binding var channels: [Source]
  @Binding var filters: ChannelFilters
  let onPlay: (Source) -> Void
  @State var loadError = ""
  @State var attempt = 0

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 8) {
        Button {
          filters.country = filters.country == "JP" ? "" : "JP"
        } label: {
          Text("日本")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .frame(height: 34)
            .foregroundStyle(filters.country == "JP" ? palette.accent : palette.muted)
            .background(filters.country == "JP" ? palette.accentSoft : palette.fill,
              in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("japanCountryFilter")
        .accessibilityAddTraits(filters.country == "JP" ? .isSelected : [])
        ChannelFilterMenu(kind: .country, values: ["JP", "CN"] + channels.compactMap(\.country), selection: $filters.country)
        if !channels.isEmpty {
          ChannelFilterMenu(
            kind: .language, values: channels.flatMap { $0.languages ?? [] }, selection: $filters.language)
          ChannelFilterMenu(
            kind: .category, values: channels.flatMap { $0.categories ?? [] }, selection: $filters.category)
        }
        Spacer(minLength: 0)
        if !filters.isEmpty {
          Button("重置") { filters = ChannelFilters() }
            .font(.caption)
        }
      }
      .font(.subheadline)
      if channels.isEmpty && loadError.isEmpty {
        ProgressView("加载电视频道目录…")
          .font(.footnote)
          .padding(.vertical, 8)
      } else if channels.isEmpty {
        Button("目录加载失败，点此重试") { attempt += 1 }
          .font(.footnote)
      }

      ScrollView {
        LazyVStack(spacing: 2) {
          if (filters.country.isEmpty || filters.country == "JP"),
            (filters.language.isEmpty || filters.language == "jpn"), filters.category.isEmpty {
            JapanOfficialLinks(showDetails: filters.country == "JP")
          }
          if !channels.isEmpty {
            HStack {
              Text("电视频道").font(.caption.weight(.semibold))
              Spacer()
              Text("社区目录线路未验证").font(.caption2)
            }
            .foregroundStyle(palette.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
          }
          ForEach((Source.tv + channels).filter(filters.matches)) { item in
            SourceRow(source: item) { onPlay(item) }
          }
        }
      }
      .scrollDismissesKeyboard(.immediately)
    }
    .task(id: attempt) {
      guard channels.isEmpty else { return }
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTest"),
          ProcessInfo.processInfo.arguments.contains("-tvDiagnosticsFixture") {
          channels = [Source(title: "日本测试频道", id: "iptv:Fixture.jp",
            lines: [URL(string: "https://example.invalid/fixture.m3u8")!], country: "JP",
            categories: ["news"], languages: ["jpn"])]
          return
        }
      #endif
      loadError = ""
      do {
        channels = try await Directory.load()
        // Publish the channel list before optional artwork; a logo outage
        // must not keep the list behind a loading spinner.
        let artwork = await ChannelLogoIndex.shared.logos()
        if !Task.isCancelled && !artwork.isEmpty {
          channels = channels.map { source in
            var enriched = source
            if let id = ChannelLogoSelection.catalogID(source.id) {
              enriched.avatar = artwork[id] ?? source.avatar
            }
            return enriched
          }
        }
      } catch {
        if !Task.isCancelled { loadError = error.localizedDescription }
      }
    }
  }
}
