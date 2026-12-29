import SwiftUI

/// 输入框里识别出直播间链接后的预览：头像、标题、播放；面板里还可以只收藏不播放。
struct ParsedSourceCard: View {
  @Environment(\.qiliuPalette) var palette
  let source: Source
  let density: SurfaceDensity
  /// 只收藏链接；为空时不显示书签按钮。
  var onSave: (() -> Void)? = nil
  let onPlay: () -> Void

  var body: some View {
    let roomy = density == .roomy
    HStack(spacing: roomy ? 12 : 10) {
      SourceAvatar(source: source, size: roomy ? 36 : 34)
      Text(source.displayTitle)
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
      Spacer()
      LiveAlertBell(source: source)
      if let onSave {
        Button(action: onSave) {
          Image(systemName: "bookmark")
            .frame(width: 40, height: 40)
        }
        .accessibilityLabel("仅收藏链接")
      }
      Button("播放", action: onPlay)
        .buttonStyle(.borderedProminent)
        .foregroundStyle(palette.onAccent)
        .accessibilityIdentifier("play")
    }
    .padding(roomy ? 12 : 10)
    .background(palette.fill, in: RoundedRectangle(cornerRadius: 12))
  }
}
