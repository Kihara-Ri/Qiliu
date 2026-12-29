import SwiftUI

/// 横屏与 iPad 画面上下两端的渐变遮罩，衬在标题和控制条后面。
/// 跟控制条一起淡入淡出，由调用方控制透明度和动画。
struct HUDScrim: View {
  @Environment(\.qiliuPalette) var palette

  var body: some View {
    VStack(spacing: 0) {
      LinearGradient(
        colors: [Color.black.opacity(palette.hudScrimTop), Color.clear],
        startPoint: .top, endPoint: .bottom
      )
      .frame(height: 100)
      Spacer()
      LinearGradient(
        colors: [Color.clear, Color.black.opacity(palette.hudScrimBottom)],
        startPoint: .top, endPoint: .bottom
      )
      .frame(height: 150)
    }
  }
}
