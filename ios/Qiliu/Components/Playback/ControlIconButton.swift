import SwiftUI

/// 控制条上的图标按钮：固定点击区域，图标切换时带系统符号过渡。
struct ControlIconButton: View {
  @Environment(\.qiliuPalette) var palette
  let systemName: String
  let label: String
  var size: CGFloat = 44
  var iconSize: CGFloat = 16
  var weight: Font.Weight = .regular
  var highlighted = false
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: systemName)
        .font(.system(size: iconSize, weight: weight))
        .foregroundStyle(highlighted ? palette.accent : palette.ink.opacity(0.94))
        .contentTransition(.symbolEffect(.replace))
        .frame(width: size, height: size)
    }
    .accessibilityLabel(label)
  }
}
