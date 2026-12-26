import SwiftUI

/// 画质菜单：「自动」加平台返回的档位，当前档位带勾。
struct QualityMenu: View {
  @EnvironmentObject var model: Playback
  let current: Source
  var fontSize: CGFloat = 14
  var height: CGFloat = 40

  private var currentLabel: String {
    model.options.first(where: { $0.id == model.selected })?.displayLabel ?? "自动"
  }

  var body: some View {
    Menu {
      Button("自动") { model.play(current, quality: "") }
      ForEach(model.options) { option in
        Button {
          model.play(current, quality: option.id)
        } label: {
          if option.id == model.selected {
            Label(option.displayLabel, systemImage: "checkmark")
          } else {
            Text(option.displayLabel)
          }
        }
      }
    } label: {
      ControlMenuLabel(text: currentLabel, fontSize: fontSize, height: height)
    }
    .accessibilityLabel("画质")
    .accessibilityValue(currentLabel)
    .accessibilityIdentifier("quality")
  }
}
