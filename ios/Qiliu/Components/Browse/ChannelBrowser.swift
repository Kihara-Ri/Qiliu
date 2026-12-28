import SwiftUI

/// 选台面板：搜索 / 粘贴链接，加「收藏 / 电视」两页。竖屏固定在画面下方，横屏和 iPad 是右侧抽屉。
/// 输入、搜索结果、电视目录与筛选都由 Viewer 持有，旋转切换布局时不会丢。
struct ChannelBrowser: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  @Binding var input: String
  @Binding var error: String
  @Binding var listTab: Int
  @Binding var channels: [Source]
  @Binding var filters: ChannelFilters
  @Binding var tvPage: TVDirectoryPage
  var focus: FocusState<Bool>.Binding
  /// 抽屉收起时为 false：不挂载输入框，收藏也不再轮询开播状态。
  let mounted: Bool
  let anchorHits: [AnchorHit]
  let anchorFailures: [String]
  let searchingAnchors: Bool
  let onRetrySearch: () -> Void
  let onSubmit: () -> Void
  let onPlay: (Source) -> Void
  let onPlayHit: (Source) -> Void
  /// 竖屏：收藏头像排和电视宫格合成一页，不分标签页。
  var unified = false
  @State private var allFavorites = false

  var body: some View {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let parsed: Source? = trimmed.isEmpty ? nil : (try? Source.parse(trimmed))
    let isKeywordSearch = !trimmed.isEmpty && !trimmed.contains("://") && parsed == nil

    VStack(spacing: 12) {
      SearchField(
        text: $input, focus: focus, density: .compact, isEditable: mounted,
        onSubmit: onSubmit, onReset: { error = "" })

      if let parsed {
        ParsedSourceCard(
          source: parsed, density: .compact,
          onSave: {
            if !model.favorites.contains(where: { $0.id == parsed.id }) {
              model.toggle(parsed)
            }
            error = ""
            listTab = 0
          },
          onPlay: onSubmit)
      } else if !error.isEmpty {
        Text(error)
          .font(.footnote)
          .foregroundStyle(palette.danger)
          .frame(maxWidth: .infinity, alignment: .leading)
      }

      if isKeywordSearch {
        SearchResults(
          query: trimmed, hits: anchorHits, failures: anchorFailures, searching: searchingAnchors, channels: $channels, preferTelevision: listTab == 1, onRetry: onRetrySearch,
          onPlay: onPlay, onPlayHit: onPlayHit)
      } else if unified {
        unifiedPage
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      } else {
        Picker("选台列表", selection: $listTab) {
          Text("收藏").tag(0)
          Text("电视").tag(1)
        }
        .pickerStyle(.segmented)
        .onChange(of: listTab) { focus.wrappedValue = false }

        if listTab == 0 {
          if model.favorites.isEmpty {
            ContentUnavailableView(
              "暂无收藏",
              systemImage: "bookmark",
              description: Text("轻点直播间或频道旁的书签即可收藏")
            )
          } else {
            FavoriteList(active: mounted, onPlay: onPlay)
          }
        } else {
          TVChannelList(channels: $channels, filters: $filters, page: $tvPage, onPlay: onPlay)
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.top, unified ? 0 : 12)
    .padding(.bottom, unified ? 0 : 12)
  }

  @ViewBuilder private var unifiedPage: some View {
    if allFavorites {
      VStack(spacing: 8) {
        HStack {
          Button { showAllFavorites(false) } label: {
            Label("返回", systemImage: "chevron.left").font(.footnote.weight(.medium))
              .frame(minHeight: 36).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("favoritesBack")
          Spacer()
          Text("全部收藏").font(.headline.weight(.semibold)).foregroundStyle(palette.ink)
          Spacer()
          Color.clear.frame(width: 44, height: 1)
        }
        if model.favorites.isEmpty {
          ContentUnavailableView("暂无收藏", systemImage: "bookmark",
            description: Text("长按主播头像或频道台标即可收藏"))
        } else {
          FavoriteList(active: mounted, onPlay: onPlay)
        }
      }
      .transition(.move(edge: .trailing).combined(with: .opacity))
    } else {
      TVChannelList(
        channels: $channels, filters: $filters, page: $tvPage, grid: true,
        lead: AnyView(FavoriteStrip(active: mounted, onPlay: onPlay) { showAllFavorites(true) }),
        onPlay: onPlay)
        .transition(.opacity)
    }
  }

  private func showAllFavorites(_ visible: Bool) {
    focus.wrappedValue = false
    withAnimation(reduced ? nil : .smooth(duration: 0.26)) { allFavorites = visible }
  }
}
