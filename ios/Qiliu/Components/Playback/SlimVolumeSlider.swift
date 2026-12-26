import SwiftUI

/// iPad 控制条上的细音量滑杆，拖动直接跟手。
struct SlimVolumeSlider: View {
  @Binding var value: Float

  var body: some View {
    GeometryReader { geo in
      let fraction = CGFloat(min(1, max(0, value)))
      let trackW = max(1, geo.size.width - 12)
      ZStack(alignment: .leading) {
        Capsule()
          .fill(Color.white.opacity(0.24))
          .frame(height: 3)
        Capsule()
          .fill(Color.white)
          .frame(width: max(3, trackW * fraction), height: 3)
        Circle()
          .fill(Color.white)
          .frame(width: 11, height: 11)
          .offset(x: trackW * fraction)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { drag in
            let next = Float(min(1, max(0, (drag.location.x - 6) / trackW)))
            value = next
          }
      )
    }
    .accessibilityLabel("音量")
  }
}
