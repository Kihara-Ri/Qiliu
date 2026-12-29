import SwiftUI

/// Cross-platform results preserve exact nickname matches, including offline rooms.
struct AnchorResults: View {
  @Environment(\.qiliuPalette) var palette
  @State private var platform = "全部"
  let hits: [AnchorHit]
  let failures: [String]
  let searching: Bool
  /// Homepage shows up to six results, after the user's platform filter.
  var limit: Int? = nil
  let onRetry: () -> Void
  let onPlay: (Source) -> Void

  private let platforms = ["全部", "Bilibili", "虎牙", "斗鱼"]
  private var filtered: [AnchorHit] {
    platform == "全部" ? hits : hits.filter { $0.platform == platform }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 8) {
        Text("主播")
          .font(.caption)
          .foregroundStyle(.secondary)
        if searching { ProgressView().controlSize(.mini) }
      }
      .padding(.horizontal, 8)

      ScrollView(.horizontal) {
        HStack(spacing: 6) {
          ForEach(platforms, id: \.self) { site in
            Button {
              withAnimation(.easeOut(duration: 0.16)) { platform = site }
            } label: {
              Text(site)
                .font(.caption.weight(platform == site ? .semibold : .regular))
                .foregroundStyle(platform == site ? palette.accent : palette.muted)
                .padding(.horizontal, 11)
                .frame(minHeight: 32)
                .background(platform == site ? palette.accentSoft : palette.fill, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(platform == site ? .isSelected : [])
            .accessibilityIdentifier("anchorFilter-\(site)")
          }
        }
        .padding(.horizontal, 8)
      }
      .scrollIndicators(.hidden)

      if !searching && !failures.isEmpty {
        HStack(spacing: 8) {
          Text("\(failures.joined(separator: "、")) 暂时无法查询")
            .font(.caption)
            .foregroundStyle(.secondary)
          Spacer(minLength: 4)
          Button("重试", action: onRetry).font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
      }

      if filtered.isEmpty && !searching {
        Text(failures.contains(platform) || (platform == "全部" && !failures.isEmpty)
          ? "部分平台尚未返回结果。可以重试或直接粘贴直播间链接。"
          : "未找到相关主播，可换个关键词或直接粘贴直播间链接。")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
      } else {
        ForEach(limit.map { Array(filtered.prefix($0)) } ?? filtered) { hit in
          SourceRow(
            source: hit.source,
            status: hit.live ? "直播中" : "未开播",
            category: hit.category,
            compact: limit != nil
          ) {
            onPlay(hit.source)
          }
        }
      }
    }
  }
}
