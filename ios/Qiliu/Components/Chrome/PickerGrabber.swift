import SwiftUI

/// 选台页顶部的拖条：上拉展开列表，下拖恢复画面，轻点切换。
struct PickerGrabber: View {
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  @Binding var collapse: PlayerCollapse
  let travel: CGFloat

  var body: some View {
    Button {
      withAnimation(CollapseDrag.animation(reduced: reduced)) {
        collapse.set(collapsed: !collapse.isCollapsed)
      }
    } label: {
      Capsule()
        .fill(palette.fillStrong)
        .frame(width: 36, height: 5)
        .frame(maxWidth: .infinity, minHeight: 28)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .modifier(CollapseDrag(collapse: $collapse, travel: travel))
    .accessibilityLabel(collapse.isCollapsed ? "恢复画面" : "展开选台列表")
    .accessibilityIdentifier("pickerGrabber")
  }
}
