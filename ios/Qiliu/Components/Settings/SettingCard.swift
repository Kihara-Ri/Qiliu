import SwiftUI

/// iPad 设置弹窗里的一块卡片。
struct SettingCard<Content: View>: View {
  @Environment(\.qiliuPalette) var palette
  let content: Content

  init(@ViewBuilder content: () -> Content) {
    self.content = content()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      content
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 12))
    .overlay(
      RoundedRectangle(cornerRadius: 12)
        .stroke(palette.line, lineWidth: 1)
    )
  }
}
