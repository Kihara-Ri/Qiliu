import SwiftUI

/// 44 pt 圆形图标按钮：设置齿轮、选台列表。
/// - fill：放在实色底上（竖屏信息栏、首页标题）。
/// - glass：浮在视频上的毛玻璃（横屏、iPad 右上角）。
struct CircleIconButton: View {
  enum Style {
    case fill, glass
  }

  @Environment(\.qiliuPalette) var palette
  let systemName: String
  let label: String
  var style: Style = .fill
  var iconSize: CGFloat = 18
  var weight: Font.Weight = .medium
  /// 展开时旋转的角度，用于设置齿轮开合。
  var rotation: Double = 0
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: iconSize, weight: weight))
        .foregroundStyle(palette.ink.opacity(style == .fill ? 0.88 : 1))
        .rotationEffect(.degrees(rotation))
        .frame(width: 44, height: 44)
        .background {
          switch style {
          case .fill:
            Circle().fill(palette.fill)
          case .glass:
            Circle().fill(.ultraThinMaterial)
              .overlay(Circle().stroke(palette.line, lineWidth: 1))
          }
        }
    }
    .accessibilityLabel(label)
  }
}
