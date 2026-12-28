import SwiftUI

/// 台标宫格的一格。放不了的频道去色并写明原因。绿点表示本机曾检测到画面（不代表现在可用）；正在看的一格用强调色。
struct ChannelTile: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  let source: Source
  let seen: Bool
  var onManage: (() -> Void)? = nil
  let onPlay: () -> Void

  var body: some View {
    let current = model.current?.id == source.id
    let down = model.unavailability(source)
    let name = TVDirectoryCatalog.channelName(source)
    Button(action: onPlay) {
      VStack(spacing: 5) {
        SourceAvatar(source: source, size: 52)
          .unavailableStyle(down != nil)
          .overlay(alignment: .topTrailing) {
            if seen && down == nil {
              Circle()
                .fill(palette.live)
                .frame(width: 9, height: 9)
                .overlay(Circle().stroke(palette.ground, lineWidth: 2))
                .offset(x: 3, y: -3)
            }
          }
        if let down {
          VStack(spacing: 1) {
            Text(name).font(.caption2)
            Text(down.label).font(.system(size: 10)).minimumScaleFactor(0.8)
          }
          .foregroundStyle(palette.muted)
          .lineLimit(1)
        } else {
          Text(name)
            .font(.caption2.weight(current ? .semibold : .regular))
            .foregroundStyle(current ? palette.accent : palette.ink)
            .lineLimit(2, reservesSpace: true)
            .multilineTextAlignment(.center)
        }
      }
      .padding(.vertical, 8)
      .padding(.horizontal, 2)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .background(current ? palette.accentSoft : Color.clear, in: RoundedRectangle(cornerRadius: 12))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .modifier(SourceQuickActions(source: source, onManage: onManage))
    .accessibilityLabel(name)
    .accessibilityValue([current ? "正在看" : "", down.map { "无法播放，" + $0.label } ?? (seen ? "曾检测到视频帧" : "线路待验证")].filter { !$0.isEmpty }.joined(separator: "，"))
  }
}

/// 固定 4 列。
struct ChannelGrid<Tile: View>: View {
  let sources: [Source]
  @ViewBuilder let tile: (Source) -> Tile

  var body: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
      ForEach(sources) { tile($0) }
    }
  }
}
