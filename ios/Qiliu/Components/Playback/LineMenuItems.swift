import SwiftUI

/// 线路菜单的选项，当前线路带勾。横屏线路菜单和竖屏「⋯」里的子菜单共用。
struct LineMenuItems: View {
  @EnvironmentObject var model: Playback
  let current: Source

  var body: some View {
    ForEach(model.lines.indices, id: \.self) { i in
      Button {
        if model.lineQualityIDs.indices.contains(i) { model.play(current, quality: model.lineQualityIDs[i]) }
        else { model.play(current, start: i) }
      } label: {
        if i == model.index {
          Label(model.qualityLabel(forLine: i) ?? "线路 \(i + 1)", systemImage: "checkmark")
        } else {
          Text(model.qualityLabel(forLine: i) ?? "线路 \(i + 1)")
        }
      }
    }
  }
}
