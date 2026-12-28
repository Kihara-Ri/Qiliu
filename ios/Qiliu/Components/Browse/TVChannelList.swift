import SwiftUI

/// Familiar channels first. All countries are a separate drill-down, never
/// a default flattened wall of global directory entries.
struct TVChannelList: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  @Binding var channels: [Source]
  @Binding var filters: ChannelFilters
  @Binding var page: TVDirectoryPage
  /// 竖屏用 4 列台标宫格；横屏和 iPad 抽屉保持列表。
  var grid = false
  /// 宫格首页顶部插入的内容（收藏头像排），跟着列表一起滚动。
  var lead: AnyView? = nil
  let onPlay: (Source) -> Void
  @AppStorage("tvDirectory.quickRegions") private var quickSetting = TVQuickRegions.automatic
  @State private var recent = [Source]()
  @State private var custom = [Source]()
  @State private var editingRegions = false
  @State private var managingSources = false
  @State private var loadError = ""
  @State private var attempt = 0
  @State private var countryQuery = ""

  private var preferred: [String] { TVQuickRegions.current(quickSetting) }
  private struct Inputs: Equatable {
    let channels, custom, recent, favorites: [Source]
    let preferred: [String]
  }
  private struct Lists {
    let directory, favorites, recentTV: [Source]
    let regions: [TVRegionSummary]
  }
  @State private var memo = Memo<Inputs, Lists>()
  private var lists: Lists {
    memo(Inputs(channels: channels, custom: custom, recent: recent, favorites: model.favorites, preferred: preferred)) {
      let saved = model.favorites.filter { !TVCustomSources.isCustom($0) }
      let watched = recent.filter { !TVCustomSources.isCustom($0) }
      let directory = TVDirectoryCatalog.unique(custom + TVDirectoryCatalog.all(channels, favorites: saved, recent: watched))
      let favorites = TVDirectoryCatalog.enrich(saved, using: directory)
      let recentTV = TVDirectoryCatalog.excluding(TVDirectoryCatalog.enrich(watched, using: directory), shown: favorites)
      return Lists(directory: directory, favorites: favorites, recentTV: Array(recentTV.prefix(6)),
        regions: TVDirectoryCatalog.regions(directory, preferred: preferred))
    }
  }
  private var directory: [Source] { lists.directory }
  private var favorites: [Source] { lists.favorites }
  private var recentTV: [Source] { lists.recentTV }
  private var regions: [TVRegionSummary] { lists.regions }

  private var featured: [Source] { TVDirectoryCatalog.featured(channels) }
  /// 首页频道和央视区提前检查；其他地区的频道太多，播放时再判断。
  private var probeTargets: [Source] {
    switch page {
    case .home: return TVDirectoryCatalog.unique(favorites + recentTV + featured + custom)
    case .countries: return []
    case .region(let country): return country == "CN" ? directory.filter(TVDirectoryCatalog.isCCTV) : []
    }
  }

  private func open(_ next: TVDirectoryPage) {
    withAnimation(reduced ? nil : .smooth(duration: 0.24)) {
      switch next {
      case .region(let country):
        filters = ChannelFilters(country: country)
      case .home, .countries:
        filters = ChannelFilters()
      }
      page = next
    }
  }

  var body: some View {
    VStack(spacing: 8) {
      switch page {
      case .home: if !grid { homeHeader }
      case .countries: drillHeader("全部频道") { open(.home) }
      case .region(let country):
        drillHeader(TVDirectoryCatalog.regionName(country)) { open(.countries) }
      }
      if case .region(let country) = page { regionalFilters(country) }
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          switch page {
          case .home: if grid { gridHome } else { home }
          case .countries: countryList
          case .region(let country): regionList(country)
          }
        }
        .padding(.bottom, 12)
      }
      .scrollDismissesKeyboard(.immediately)
      .id(page)
    }
    .modifier(TVDirectoryLoading(channels: $channels, error: $loadError, attempt: attempt))
    .onAppear { refreshPersonalSources() }
    .task(id: probeTargets.map(\.id)) { await model.checkAvailability(probeTargets) }
    .onReceive(NotificationCenter.default.publisher(for: TVViewingHistory.changed)) { _ in refreshPersonalSources() }
    .onReceive(NotificationCenter.default.publisher(for: TVCustomSources.changed)) { _ in refreshPersonalSources() }
    .sheet(isPresented: $editingRegions) {
      TVQuickRegionsSheet(stored: $quickSetting, available: regions.map(\.code))
    }
    .sheet(isPresented: $managingSources) {
      TVCustomSourceManager(entries: $custom, defaultCountry: filters.country)
    }
  }

  private func refreshPersonalSources() {
    let store = TVDirectoryStorage.defaults
    recent = TVViewingHistory.read(store: store)
    custom = TVCustomSources.read(store: store)
  }

  private var homeHeader: some View {
    HStack {
      Text("常用").font(.headline.weight(.semibold)).foregroundStyle(palette.ink)
      Spacer()
      Button {
        open(.countries)
      } label: {
        Label("全部频道", systemImage: "globe.asia.australia")
          .font(.footnote.weight(.medium))
          .padding(.horizontal, 10).frame(minHeight: 36)
          .background(palette.fill, in: Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("allTVCountries")
    }
    .padding(.horizontal, 4)
  }

  private func drillHeader(_ title: String, back: @escaping () -> Void) -> some View {
    HStack {
      Button(action: back) {
        Label("返回", systemImage: "chevron.left").font(.footnote.weight(.medium))
      }
      .buttonStyle(.plain).frame(minHeight: 36)
      .accessibilityIdentifier("tvDirectoryBack")
      Spacer()
      Text(title).font(.headline.weight(.semibold)).lineLimit(1)
      Spacer()
      Button("常用") { open(.home) }.font(.footnote.weight(.medium))
        .accessibilityIdentifier("tvDirectoryHome")
    }.padding(.horizontal, 4)
  }

  private var gridHome: some View {
    let shown = favorites + recentTV
    let common = shown + TVDirectoryCatalog.excluding(featured, shown: shown)
    return VStack(alignment: .leading, spacing: 10) {
      if let lead { lead }

      HStack(spacing: 2) {
        Text("常用").font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
          .padding(.horizontal, 4)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 2) {
            ForEach(preferred, id: \.self) { country in
              RegionTag(code: country) { open(.region(country)) }
            }
            Button { editingRegions = true } label: {
              Image(systemName: preferred.isEmpty ? "plus" : "pencil")
                .font(.caption).foregroundStyle(palette.muted)
                .frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("编辑常用地区")
            .accessibilityIdentifier("editTVRegions")
          }
        }
        Button { open(.countries) } label: {
          Label("全部频道", systemImage: "globe.asia.australia")
            .font(.caption.weight(.medium)).foregroundStyle(palette.ink)
            .padding(.horizontal, 10).frame(minHeight: 32)
            .background(palette.fill, in: Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityIdentifier("allTVCountries")
      }

      channelGrid(common)

      HStack {
        Text("自定义").font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
        Spacer()
        Button(custom.isEmpty ? "添加" : "管理") { managingSources = true }
          .font(.caption.weight(.medium)).foregroundStyle(palette.muted)
          .frame(minWidth: 44, minHeight: 36, alignment: .trailing)
          .accessibilityIdentifier("manageCustomTV")
      }
      .padding(.horizontal, 4)
      if custom.isEmpty {
        Text("添加自己的 HTTPS 源，或导入 M3U 频道列表。")
          .font(.caption).foregroundStyle(palette.muted).padding(.horizontal, 4)
      } else {
        ChannelGrid(sources: customOrder) { source in
          ChannelTile(
            source: source, seen: TVViewingHistory.hasPlayed(source, in: recent),
            onManage: { managingSources = true }
          ) { onPlay(source) }
        }
      }
      Text("绿点：本机曾检测到画面。灰色：目前放不了，点开看原因或重试。长按台标可收藏。")
        .font(.caption2).foregroundStyle(palette.muted).padding(.horizontal, 4)
    }
    .padding(.horizontal, 2)
  }

  private func channelGrid(_ sources: [Source]) -> some View {
    ChannelGrid(sources: sources) { source in
      ChannelTile(source: source, seen: TVViewingHistory.hasPlayed(source, in: recent)) { onPlay(source) }
    }
  }

  /// 同一组频道在竖屏是宫格，在抽屉里是一行一个。
  @ViewBuilder
  private func channelItems(_ sources: [Source]) -> some View {
    if grid {
      channelGrid(sources)
    } else {
      ForEach(sources) { row($0) }
    }
  }

  private var home: some View {
    VStack(alignment: .leading, spacing: 16) {
      if !favorites.isEmpty {
        sectionHeader("我的电视收藏", icon: "bookmark")
        VStack(spacing: 1) { ForEach(favorites) { row($0) } }
      }
      if !recentTV.isEmpty {
        sectionHeader("最近观看", icon: "clock")
        VStack(spacing: 1) { ForEach(recentTV) { row($0) } }
      }

      HStack {
        sectionHeader("常用地区", icon: "map")
        Spacer()
        Button("编辑") { editingRegions = true }.font(.caption.weight(.semibold))
          .accessibilityIdentifier("editTVRegions")
      }
      if preferred.isEmpty {
        Button("添加地区快捷入口") { editingRegions = true }
          .font(.footnote).frame(maxWidth: .infinity, minHeight: 44)
      } else {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
          ForEach(preferred, id: \.self) { country in
            regionButton(country)
          }
        }
      }

      let curated = TVDirectoryCatalog.excluding(featured, shown: favorites + recentTV)
      if !curated.isEmpty {
        sectionHeader("精选电视", icon: "tv")
        VStack(spacing: 1) { ForEach(curated) { row($0) } }
      }

      if favorites.isEmpty && recentTV.isEmpty {
        Text("点频道旁的书签加入我的电视收藏，成功观看后会自动出现在最近观看。")
          .font(.caption).foregroundStyle(palette.muted)
          .padding(.horizontal, 4)
      }

      HStack {
        sectionHeader("自定义频道", icon: "plus.rectangle.on.folder")
        Spacer()
        Button(custom.isEmpty ? "添加" : "管理") { managingSources = true }
          .font(.caption.weight(.semibold))
          .accessibilityIdentifier("manageCustomTV")
      }
      if custom.isEmpty {
        Text("添加自己的 HTTPS 源，或导入 M3U 频道列表。")
          .font(.caption).foregroundStyle(palette.muted).padding(.horizontal, 4)
      } else {
        VStack(spacing: 2) {
          ForEach(customOrder) { source in customRow(source) }
        }
      }
    }
    .padding(.horizontal, 2)
  }

  private var customOrder: [Source] {
    let ids = recent.map(\.id)
    return custom.enumerated().sorted { a, b in
      let ap = ids.firstIndex(of: a.element.id) ?? Int.max
      let bp = ids.firstIndex(of: b.element.id) ?? Int.max
      return ap == bp ? a.offset < b.offset : ap < bp
    }.map(\.element)
  }

  private func customRow(_ source: Source) -> some View {
    let down = model.unavailability(source)
    return HStack(spacing: 8) {
      Button {
        onPlay(source)
      } label: {
        HStack(spacing: 10) {
          SourceAvatar(source: source, size: 36).unavailableStyle(down != nil)
          VStack(alignment: .leading, spacing: 3) {
            Text(source.title).font(.subheadline).foregroundStyle(down == nil ? palette.ink : palette.muted).lineLimit(1)
            Text("自定义 · " + (down?.label ?? (TVViewingHistory.hasPlayed(source, in: recent) ? "最近观看" : "待验证")))
              .font(.caption).foregroundStyle(palette.muted)
          }
          Spacer()
        }.frame(minHeight: 48).contentShape(Rectangle())
      }.buttonStyle(.plain)
      Button { managingSources = true } label: {
        Image(systemName: "ellipsis").frame(width: 44, height: 44)
      }.buttonStyle(.plain).accessibilityLabel("管理自定义频道")
    }
    .padding(.horizontal, 8)
    .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 10))
  }

  private func sectionHeader(_ title: String, icon: String) -> some View {
    Label(title, systemImage: icon)
      .font(.subheadline.weight(.semibold))
      .foregroundStyle(palette.ink)
      .padding(.horizontal, 4)
  }

  private func regionButton(_ country: String) -> some View {
    Button {
      open(.region(country))
    } label: {
      HStack(spacing: 8) {
        Text(TVDirectoryCatalog.flag(country)).font(.title3).accessibilityHidden(true)
        Text(TVDirectoryCatalog.regionName(country)).font(.subheadline.weight(.medium))
          .lineLimit(1)
        Spacer(minLength: 4)
        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(palette.muted)
      }
      .foregroundStyle(palette.ink)
      .padding(.horizontal, 12).frame(minHeight: 48)
      .background(palette.fill, in: RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(country == "JP" ? "japanCountryFilter" : "tvCountry-\(country)")
  }

  private var countryList: some View {
    VStack(spacing: 8) {
      TextField("搜索国家或地区", text: $countryQuery)
        .font(.subheadline)
        .padding(.horizontal, 12).frame(height: 40)
        .background(palette.fill, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("tvCountrySearch")
      loading
      ForEach(regions.filter {
        countryQuery.isEmpty || TVDirectoryCatalog.regionName($0.code).localizedCaseInsensitiveContains(countryQuery)
          || $0.code.localizedCaseInsensitiveContains(countryQuery)
      }) { item in
        Button {
          open(.region(item.code))
        } label: {
          HStack(spacing: 10) {
            Text(TVDirectoryCatalog.flag(item.code)).accessibilityHidden(true)
            Text(TVDirectoryCatalog.regionName(item.code)).font(.subheadline)
            Spacer()
            Text("\(item.count) 个")
              .font(.caption).foregroundStyle(palette.muted)
            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(palette.muted)
          }
          .frame(minHeight: 44).padding(.horizontal, 10)
          .contentShape(Rectangle())
        }.buttonStyle(.plain)
          .accessibilityIdentifier("allTVRegion-\(item.code)")
      }
    }
  }

  @ViewBuilder
  private func regionalFilters(_ country: String) -> some View {
    let local = directory.filter { $0.country == country }
    HStack(spacing: 8) {
      ChannelFilterMenu(kind: .language, values: local.flatMap { $0.languages ?? [] }, selection: $filters.language)
      ChannelFilterMenu(kind: .category, values: local.flatMap { $0.categories ?? [] }, selection: $filters.category)
      Spacer()
      if !filters.language.isEmpty || !filters.category.isEmpty {
        Button("重置") { filters = ChannelFilters(country: country) }.font(.caption)
      }
    }
  }

  @ViewBuilder
  private func regionList(_ country: String) -> some View {
    let local = directory.filter { $0.country == country && filters.matches($0) }
    VStack(alignment: .leading, spacing: 12) {
      loading

      if country == "CN" {
        let cctv = local.filter(TVDirectoryCatalog.isCCTV)
        let news = TVDirectoryCatalog.excluding(local.filter { $0.categories?.contains("news") == true }, shown: cctv)
        let others = TVDirectoryCatalog.excluding(local, shown: cctv + news)
        if !cctv.isEmpty {
          sectionHeader("央视", icon: "tv"); channelItems(cctv)
        }
        if !news.isEmpty { sectionHeader("新闻", icon: "newspaper"); channelItems(news) }
        if !others.isEmpty { sectionHeader("地方与其他频道", icon: "list.bullet"); channelItems(others) }
      } else if !local.isEmpty {
        directoryLabel
        channelItems(local)
      }
      if local.isEmpty && (!channels.isEmpty || !loadError.isEmpty) {
        Text("当前没有匹配的播放线路。").font(.footnote).foregroundStyle(palette.muted)
      }
      if country == "JP" {
        if filters.language.isEmpty || filters.language == "jpn" {
          if filters.category.isEmpty || filters.category == "news" { TVAuthorizedNewsSection(entries: TVAuthorizedNews.japan) }
        }
        Text("这里只列有原生播放线路的频道。没有线路的电视台不会以网页入口充数。")
          .font(.caption).foregroundStyle(palette.muted)
        Button { managingSources = true } label: {
          Label("添加自己的直播源", systemImage: "plus")
            .font(.footnote.weight(.medium))
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(palette.fill, in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
      }
    }
  }

  private var directoryLabel: some View {
    Text("应用内播放 · 线路质量因来源而异").font(.caption).foregroundStyle(palette.muted)
      .padding(.horizontal, 4)
  }

  @ViewBuilder private var loading: some View {
    if channels.isEmpty && loadError.isEmpty {
      ProgressView("加载频道目录…").font(.caption).padding(.vertical, 8)
    } else if channels.isEmpty {
      Button("目录加载失败，重试") { attempt += 1 }.font(.caption)
    }
  }

  private func row(_ source: Source) -> some View {
    SourceRow(source: source,
      status: TVViewingHistory.hasPlayed(source, in: recent) ? "曾检测到视频帧" : "线路待验证",
      category: source.country.map(TVDirectoryCatalog.regionName) ?? "", compact: true) {
      onPlay(source)
    }
  }
}
