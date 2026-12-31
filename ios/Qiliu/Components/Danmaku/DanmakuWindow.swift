import SwiftUI

/// 横屏与 iPad 的弹幕小窗：拖标题移动、拖右下角改大小，位置、大小和底色记在本机。
struct DanmakuWindow: View {
  @ObservedObject var feed: DanmakuFeed
  /// 可摆放的区域。
  let area: CGSize
  let onClose: () -> Void
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceTransparency) var reduceTransparency
  @AppStorage("danmakuAlpha") private var alpha = 0.6
  // 以距右边的距离记位置：放在右侧的窗口在区域变化后仍在右侧。负数表示还没移动过。
  @AppStorage("danmakuRight") private var right = -1.0
  @AppStorage("danmakuTop") private var top = -1.0
  @AppStorage("danmakuWidth") private var width = -1.0
  @AppStorage("danmakuHeight") private var height = -1.0
  @State private var dragStart: DanmakuBox?

  private var box: DanmakuBox {
    let saved = right < 0 || width < 0
      ? DanmakuBox(right: 16, top: 68, width: 320, height: min(420, area.height - 68 - 84))
      : DanmakuBox(right: right, top: top, width: width, height: height)
    return saved.fitted(in: area)
  }

  var body: some View {
    let box = box
    DanmakuPanel(feed: feed, alpha: $alpha, moveGesture: drag(resize: false), onClose: onClose)
      .frame(width: box.width, height: box.height)
      .background {
        let shape = RoundedRectangle(cornerRadius: 16)
        if reduceTransparency {
          shape.fill(palette.panel)
        } else {
          shape.fill(.ultraThinMaterial).opacity(alpha)
            .overlay(shape.fill(Color.black.opacity(alpha)))
        }
      }
      .clipShape(RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.line, lineWidth: 1))
      .overlay(alignment: .bottomTrailing) {
        Image(systemName: "arrow.down.right")
          .font(.system(size: 10, weight: .bold))
          .foregroundStyle(palette.muted)
          .frame(width: 36, height: 36)
          .contentShape(Rectangle())
          .gesture(drag(resize: true))
          .accessibilityLabel("调整弹幕窗口大小")
      }
      .shadow(color: .black.opacity(0.34), radius: 16, y: 8)
      .padding(.top, box.top)
      .padding(.trailing, box.right)
      .frame(width: area.width, height: area.height, alignment: .topTrailing)
  }

  private func drag(resize: Bool) -> AnyGesture<Void> {
    AnyGesture(
      DragGesture(minimumDistance: 4, coordinateSpace: .global)
        .onChanged { value in
          let from = dragStart ?? box
          dragStart = from
          let next = from.changed(by: value.translation, resize: resize, in: area)
          (right, top, width, height) = (next.right, next.top, next.width, next.height)
        }
        .onEnded { _ in dragStart = nil }
        .map { _ in () })
  }
}
