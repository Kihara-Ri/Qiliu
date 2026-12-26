import SwiftUI

/// iPad 设置「外观与控制」：配色、侧栏通透度、右上角按钮可见度与位置。
/// 直接读写与 Viewer 相同的偏好键，改动即时生效。
struct AppearanceSettingsPane: View {
  @AppStorage("ice") var ice = false
  @AppStorage("panelAlpha") var panelAlpha = 0.9
  @AppStorage("gearAlpha") var gearAlpha = 1.0
  @AppStorage("idleAlpha") var idleAlpha = 0.25
  @AppStorage("gearX") var gearX = 1.0
  @AppStorage("gearY") var gearY = 0.0
  /// 「调整位置」：关闭弹窗，进入拖动按钮的模式。
  let onAdjustPosition: () -> Void

  var body: some View {
    VStack(spacing: 12) {
      SettingCard {
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text("主题配色").font(.subheadline.weight(.semibold))
            Text("作用于强调色，底色随之微调冷暖").font(.caption).foregroundStyle(.secondary)
          }
          Spacer()
          Picker("配色", selection: $ice) {
            Text("暖色").tag(false)
            Text("冰蓝").tag(true)
          }
          .pickerStyle(.segmented)
          .frame(width: 140)
        }
      }

      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2), spacing: 12) {
        SettingCard {
          percentSlider("面板不透明度", value: $panelAlpha, range: 0.4...1)
          Text("调节横屏与 iPad 选台侧栏的磨砂通透程度。").font(.caption).foregroundStyle(.secondary)
        }

        SettingCard {
          percentSlider("按钮可见度", value: $gearAlpha, range: 0.25...1)
          percentSlider("静止时可见度", value: $idleAlpha, range: 0.05...1)
          HStack(spacing: 8) {
            Button("调整位置", action: onAdjustPosition)
              .buttonStyle(.bordered)
            Button("恢复默认", action: restoreDefaults)
              .buttonStyle(.bordered)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func percentSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
    HStack {
      Text(title).font(.subheadline.weight(.medium))
      Spacer()
      Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
        .font(.caption.monospacedDigit())
        .foregroundStyle(.secondary)
    }
    Slider(value: value, in: range)
  }

  private func restoreDefaults() {
    gearX = 1
    gearY = 0
    ice = false
    panelAlpha = 0.9
    gearAlpha = 1
    idleAlpha = 0.25
  }
}
