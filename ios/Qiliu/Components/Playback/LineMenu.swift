import SwiftUI

/// 横屏控制条上的线路菜单。只有一条线路时不显示，由调用方判断。
struct LineMenu: View {
  @EnvironmentObject var model: Playback
  let current: Source
  var fontSize: CGFloat = 14
  var height: CGFloat = 40

  var body: some View {
    Menu {
      LineMenuItems(current: current)
    } label: {
      ControlMenuLabel(text: "线路 \(model.index + 1)", fontSize: fontSize, height: height)
    }
    .accessibilityLabel("线路")
    .accessibilityValue("线路 \(model.index + 1)")
  }
}
