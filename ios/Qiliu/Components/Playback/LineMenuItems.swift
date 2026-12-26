import SwiftUI

/// 线路菜单的选项，当前线路带勾。横屏线路菜单和竖屏「⋯」里的子菜单共用。
struct LineMenuItems: View {
  @EnvironmentObject var model: Playback
  let current: Source

  var body: some View {
    ForEach(model.lines.indices, id: \.self) { i in
      Button {
        model.play(current, start: i)
      } label: {
        if i == model.index {
          Label("线路 \(i + 1)", systemImage: "checkmark")
        } else {
          Text("线路 \(i + 1)")
        }
      }
    }
  }
}
