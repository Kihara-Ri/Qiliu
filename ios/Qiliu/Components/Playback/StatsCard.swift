import SwiftUI

/// 播放数据浮层。播放器的统计文本不进 @Published，这里每秒读一次。
struct StatsCard: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { _ in
      VStack(alignment: .leading, spacing: 6) {
        Text("播放数据")
          .font(.caption.weight(.semibold))
          .foregroundStyle(palette.accent)
        Text(model.details)
          .font(.caption.monospacedDigit())
          .foregroundStyle(palette.ink.opacity(0.88))
          .frame(maxWidth: 320, alignment: .leading)
      }
      .padding(12)
      .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
      .overlay(
        RoundedRectangle(cornerRadius: 14)
          .stroke(palette.line, lineWidth: 1)
      )
    }
  }
}
