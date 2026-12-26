import SwiftUI

/// 连接中旋转、失败时静止的细圆环，围在主播头像外。
struct OrbitalRing: View {
  let active: Bool
  let color: Color
  @State private var spinning = false

  var body: some View {
    ZStack {
      Circle()
        .stroke(Color.white.opacity(0.1), lineWidth: 2)
      if active {
        Circle()
          .trim(from: 0, to: 0.34)
          .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round))
          .rotationEffect(.degrees(spinning ? 360 : 0))
          .onAppear {
            withAnimation(.linear(duration: 1.05).repeatForever(autoreverses: false)) {
              spinning = true
            }
          }
      } else {
        Circle()
          .stroke(color, lineWidth: 2)
      }
    }
  }
}
