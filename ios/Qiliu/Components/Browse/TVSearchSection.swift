import SwiftUI

/// A shared keyword section for portrait, drawer and landscape lobby. Public
/// directory data is loaded on demand even if the TV page was never opened.
struct TVSearchSection: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Binding var channels: [Source]
  let query: String
  let onPlay: (Source) -> Void
  @AppStorage("tvDirectory.quickRegions") private var quickSetting = TVQuickRegions.automatic
  @State private var recent = [Source]()
  @State private var custom = [Source]()
  @State private var loadError = ""
  @State private var attempt = 0
  @State private var showAll = false

  private var official: [OfficialTVEntry] { OfficialTVEntry.search(query) }
  private var tv: [Source] {
    let favorites = model.favorites.filter(TVDirectoryCatalog.isTV)
    let all = TVDirectoryCatalog.unique(custom + TVDirectoryCatalog.all(channels, favorites: favorites, recent: recent))
    let ranked = TVDirectoryCatalog.search(query, sources: all,
      favoriteIDs: Set(favorites.map(TVDirectoryCatalog.identity)),
      recent: recent.map(TVDirectoryCatalog.identity), preferred: TVQuickRegions.current(quickSetting))
    // If a matching official page exists, prefer it to its unverified copy;
    // preserve explicitly saved user channels in search.
    let officialIDs = Set(official.flatMap(\.excludedCatalogIDs).map { "channel:" + $0.lowercased() })
    let savedIDs = Set(favorites.map(TVDirectoryCatalog.identity))
    return ranked.filter { !officialIDs.contains(TVDirectoryCatalog.identity($0)) || savedIDs.contains(TVDirectoryCatalog.identity($0)) }
  }

  var body: some View {
    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        if !official.isEmpty {
          HStack {
            Text("官方观看").font(.caption.weight(.semibold))
            Spacer()
            Text("外部网页 / 官方播放器").font(.caption2)
          }.foregroundStyle(palette.muted).padding(.horizontal, 8)
          ForEach(official) { item in OfficialTVLinkRow(entry: item).padding(.horizontal, 8) }
        }
        let matches = tv
        if !matches.isEmpty {
          HStack {
            Text("电视频道").font(.caption.weight(.semibold))
            Spacer()
            Text("目录线路尚未验证").font(.caption2)
          }.foregroundStyle(palette.muted).padding(.horizontal, 8)
          ForEach(showAll ? matches : Array(matches.prefix(20))) { item in
            SourceRow(source: item,
              status: TVCustomSources.isCustom(item) ? "自定义" : nil,
              category: item.country.map(TVDirectoryCatalog.regionName) ?? "",
              compact: true) { onPlay(item) }
          }
          if matches.count > 20 && !showAll {
            Button("显示全部 \(matches.count) 个结果") { showAll = true }
              .font(.caption.weight(.medium)).padding(.horizontal, 8)
          }
        }
        if channels.isEmpty && loadError.isEmpty {
          ProgressView("搜索全部电视频道…").font(.caption)
            .padding(.horizontal, 8)
        } else if channels.isEmpty {
          Button("电视目录暂不可用，重试") { attempt += 1 }.font(.caption)
            .padding(.horizontal, 8)
        }
      }
      .modifier(TVDirectoryLoading(channels: $channels, error: $loadError, attempt: attempt))
      .onAppear { refresh() }
      .onChange(of: query) { _, _ in showAll = false }
      .onReceive(NotificationCenter.default.publisher(for: TVViewingHistory.changed)) { _ in refresh() }
      .onReceive(NotificationCenter.default.publisher(for: TVCustomSources.changed)) { _ in refresh() }
    }
  }

  private func refresh() {
    recent = TVViewingHistory.read(store: TVDirectoryStorage.defaults)
    custom = TVCustomSources.read(store: TVDirectoryStorage.defaults)
  }
}
