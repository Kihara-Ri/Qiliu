import SwiftUI

/// 上拉 / 下拖手势。用全局坐标：手势所在的视图会跟着画面一起移动。
struct CollapseDrag: ViewModifier {
  @Environment(\.accessibilityReduceMotion) var reduced
  @Binding var collapse: PlayerCollapse
  let travel: CGFloat
  @GestureState private var touching = false

  static func animation(reduced: Bool) -> Animation? {
    reduced ? nil : .spring(response: 0.36, dampingFraction: 0.88)
  }

  func body(content: Content) -> some View {
    content
      // 拖条和迷你条里都有按钮，拖动要优先于它们的点按；不足 8 pt 仍算点按。
      .highPriorityGesture(
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
          .updating($touching) { _, state, _ in state = true }
          .onChanged { collapse.drag(by: $0.translation.height, travel: travel) }
          .onEnded { value in
            withAnimation(Self.animation(reduced: reduced)) {
              collapse.endDrag(predicted: value.predictedEndTranslation.height, travel: travel)
            }
          }
      )
      .onChange(of: touching) { _, isTouching in
        // 手势被系统打断时没有 onEnded，停在半路要吸附回去。
        if !isTouching && collapse.isDragging {
          withAnimation(Self.animation(reduced: reduced)) { collapse.set(collapsed: collapse.isCollapsed) }
        }
      }
  }
}
