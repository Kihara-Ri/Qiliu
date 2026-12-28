import SwiftUI

/// 带状态圈的主播头像：强调色圈是正在看，绿圈是开播，未开播压暗。
struct LiveRingAvatar: View {
  enum State {
    case watching, live, idle, offline
  }

  @Environment(\.qiliuPalette) var palette
  let source: Source
  let state: State
  var size: CGFloat = 52

  private var ring: Color {
    switch state {
    case .watching: return palette.accent
    case .live: return palette.live
    case .idle, .offline: return .clear
    }
  }

  var body: some View {
    SourceAvatar(source: source, size: size)
      .opacity(state == .offline ? 0.45 : 1)
      .padding(4)
      .overlay(Circle().strokeBorder(ring, lineWidth: 2))
  }
}
