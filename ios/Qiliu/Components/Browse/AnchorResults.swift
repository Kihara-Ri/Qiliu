import SwiftUI

/// 按关键词并发搜索虎牙、Bilibili、斗鱼主播的结果。
struct AnchorResults: View {
  let hits: [AnchorHit]
  let searching: Bool
  /// 首页只列前 6 条。
  var limit: Int? = nil
  let onPlay: (Source) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 8) {
        Text("主播（虎牙 / Bilibili / 斗鱼）")
          .font(.caption)
          .foregroundStyle(.secondary)
        if searching {
          ProgressView().controlSize(.mini)
        }
      }
      .padding(.horizontal, 8)

      if hits.isEmpty && !searching {
        Text("未找到相关主播，可换个关键词或直接粘贴直播间链接。")
          .font(.footnote)
          .foregroundStyle(.secondary)
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
      } else {
        ForEach(limit.map { Array(hits.prefix($0)) } ?? hits) { hit in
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
