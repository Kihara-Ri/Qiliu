import SwiftUI

/// 弹幕记录：最近 3 分钟整理过的发言。竖屏放在画面下方，横屏与 iPad 由 DanmakuWindow 浮在画面上。
struct DanmakuPanel: View {
  @ObservedObject var feed: DanmakuFeed
  @Environment(\.qiliuPalette) var palette
  @AppStorage("danmakuSize") private var size = 16.0
  /// 只有浮窗需要调底色浓淡。
  var alpha: Binding<Double>? = nil
  /// 拖动标题移动浮窗。
  var moveGesture: AnyGesture<Void>? = nil
  let onClose: () -> Void
  @State private var tuning = false

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        HStack(spacing: 8) {
          Text("弹幕").font(.system(size: 13, weight: .semibold)).foregroundStyle(palette.ink)
          Text("最近 3 分钟").font(.system(size: 12)).foregroundStyle(palette.muted)
          Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(moveGesture ?? AnyGesture(TapGesture().map { _ in () }), including: moveGesture == nil ? .subviews : .all)
        headButton("slider.horizontal.3", label: alpha == nil ? "调整字号" : "调整透明度和字号", on: tuning) {
          tuning.toggle()
        }
        headButton("xmark", label: "收起弹幕记录", on: false, action: onClose)
      }
      .frame(height: 44)
      .padding(.leading, 14)
      .padding(.trailing, 2)

      if tuning {
        VStack(spacing: 2) {
          if let alpha { slider("底色", value: alpha, range: 0.2...0.95, step: 0.05) }
          slider("字号", value: $size, range: 13...22, step: 1)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
      }

      DanmakuList(feed: feed, size: size)
    }
  }

  private func headButton(_ icon: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(on ? palette.ink : palette.muted)
        .frame(width: 34, height: 34)
        .background(on ? palette.fillStrong : .clear, in: RoundedRectangle(cornerRadius: 10))
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .accessibilityLabel(label)
  }

  private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
    HStack(spacing: 10) {
      Text(title).font(.caption).foregroundStyle(palette.muted)
      Slider(value: value, in: range, step: step).accessibilityLabel(title)
    }
    .tint(palette.accent)
  }
}
