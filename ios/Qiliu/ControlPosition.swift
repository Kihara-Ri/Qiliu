import SwiftUI

/// Store travel as fractions so the same positions also work after rotation and split view resizing.
struct ControlPosition: ViewModifier {
  let bounds: CGSize
  let enabled: Bool
  @Binding var x: Double
  @Binding var y: Double
  @GestureState private var translation = CGSize.zero

  func body(content: Content) -> some View {
    let width = max(1, bounds.width - 62)
    let height = max(1, bounds.height - 62)
    let offsetX = min(width, max(0, x * width + translation.width))
    let offsetY = min(height, max(0, y * height + translation.height))
    content
      .gesture(
        DragGesture(coordinateSpace: .global)
          .updating($translation) { value, state, _ in state = value.translation }
          .onEnded { value in
            x = min(1, max(0, x + value.translation.width / width))
            y = min(1, max(0, y + value.translation.height / height))
          }, including: enabled ? .all : .subviews
      )
      .offset(x: offsetX - width, y: offsetY)
  }
}
