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

  private struct Inputs: Equatable {
    let query: String
    let channels, custom, recent, favorites: [Source]
    let preferred: [String]
  }
  @State private var memo = Memo<Inputs, [Source]>()
  private var tv: [Source] {
    let preferred = TVQuickRegions.current(quickSetting)
    return memo(Inputs(query: query, channels: channels, custom: custom, recent: recent, favorites: model.favorites, preferred: preferred)) {
      search(preferred)
    }
  }
  private func search(_ preferred: [String]) -> [Source] {
    let favorites = model.favorites.filter(TVDirectoryCatalog.isTV)
    let all = TVDirectoryCatalog.unique(custom + TVDirectoryCatalog.all(channels, favorites: favorites, recent: recent))
    return TVDirectoryCatalog.nativeSearch(query, sources: all,
      favoriteIDs: Set(favorites.map(TVDirectoryCatalog.identity)),
      recent: recent.map(TVDirectoryCatalog.identity), preferred: preferred)
  }

  var body: some View {
    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        let matches = tv
        if !matches.isEmpty {
          HStack {
            Text("电视频道").font(.caption.weight(.semibold))
            Spacer()
            Text("应用内播放").font(.caption2)
          }.foregroundStyle(palette.muted).padding(.horizontal, 8)
          ForEach(showAll ? matches : Array(matches.prefix(20))) { item in
            SourceRow(source: item,
              status: TVViewingHistory.hasPlayed(item, in: recent) ? "曾检测到视频帧" : TVCustomSources.isCustom(item) ? "自定义 · 未验证" : "线路待验证",
              category: item.country.map(TVDirectoryCatalog.regionName) ?? "",
              compact: true) { onPlay(item) }
          }
          if matches.count > 20 && !showAll {
            Button("显示全部 \(matches.count) 个结果") { showAll = true }
              .font(.caption.weight(.medium)).padding(.horizontal, 8)
          }
        }
        TVAuthorizedNewsSection(entries: TVAuthorizedNews.search(query))
        if channels.isEmpty && loadError.isEmpty {
          ProgressView("搜索全部电视频道…").font(.caption)
            .padding(.horizontal, 8)
        } else if channels.isEmpty {
          Button("电视目录暂不可用，重试") { attempt += 1 }.font(.caption)
            .padding(.horizontal, 8)
        } else if matches.isEmpty && TVAuthorizedNews.search(query).isEmpty {
          Text("未找到带播放线路的电视频道。可在电视页添加自己的合法直播源。")
            .font(.caption).foregroundStyle(palette.muted).padding(.horizontal, 8)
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
