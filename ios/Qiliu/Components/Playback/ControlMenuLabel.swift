import SwiftUI

/// 控制条里文字菜单（画质、线路）的标签，不随文字长短被压缩。
struct ControlMenuLabel: View {
  @Environment(\.qiliuPalette) var palette
  let text: String
  var fontSize: CGFloat = 14
  var height: CGFloat = 40

  var body: some View {
    Text(text)
      .font(.system(size: fontSize, weight: .medium))
      .foregroundStyle(palette.ink.opacity(0.94))
      .lineLimit(1)
      .fixedSize()
      .padding(.horizontal, 10)
      .frame(height: height)
  }
}
