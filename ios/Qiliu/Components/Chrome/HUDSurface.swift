import SwiftUI

/// 浮在视频上的控件底板：毛玻璃加一层深色底、细描边和投影。
/// 横屏控制条、播放数据浮层共用，保证在亮画面上也有足够对比度。
/// 打开「降低透明度」时改为实色面板。
struct HUDSurface<S: Shape>: ViewModifier {
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceTransparency) var reduceTransparency
  let shape: S

  func body(content: Content) -> some View {
    content
      .background {
        if reduceTransparency {
          shape.fill(palette.panel)
        } else {
          shape.fill(.regularMaterial)
            .overlay(shape.fill(palette.hudTint))
        }
      }
      .overlay(shape.stroke(palette.line, lineWidth: 1))
      .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
  }
}

extension View {
  /// 给浮在视频上的控件加 HUDSurface 底板。
  func hudSurface<S: Shape>(_ shape: S) -> some View {
    modifier(HUDSurface(shape: shape))
  }
}
