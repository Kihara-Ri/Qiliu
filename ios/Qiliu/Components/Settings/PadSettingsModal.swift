import SwiftUI

/// iPad 居中的双栏设置弹窗：左侧分页，右侧内容。iPhone 用 PhoneSettingsSheet。
struct PadSettingsModal: View {
  @Environment(\.qiliuPalette) var palette
  let size: CGSize
  @Binding var selection: SettingsTab
  @Binding var account: String
  @Binding var avatar: URL?
  let onLogin: () -> Void
  let onClose: () -> Void
  let onAdjustPosition: () -> Void

  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        Text("设置")
          .font(.headline)
          .padding(.horizontal, 10)
          .padding(.bottom, 8)
        ForEach(SettingsTab.allCases) { tab in
          Button {
            selection = tab
          } label: {
            HStack(spacing: 9) {
              Image(systemName: tab.icon)
                .font(.system(size: 14))
                .foregroundStyle(selection == tab ? palette.accent : .secondary)
                .frame(width: 18)
              Text(tab.rawValue)
                .font(.system(size: 13.5, weight: selection == tab ? .semibold : .medium))
              Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(
              selection == tab ? palette.fillStrong : Color.clear,
              in: RoundedRectangle(cornerRadius: 9)
            )
          }
          .foregroundStyle(selection == tab ? palette.ink : .secondary)
        }
        Spacer()
      }
      .padding(14)
      .frame(width: 164)
      .background(palette.fillSubtle)
      .overlay(alignment: .trailing) {
        Rectangle().fill(palette.line).frame(width: 1)
      }

      VStack(spacing: 0) {
        HStack {
          Text(selection.rawValue)
            .font(.system(size: 15, weight: .semibold))
          Spacer()
          Button {
            onClose()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(.secondary)
              .frame(width: 34, height: 34)
              .background(palette.fill, in: RoundedRectangle(cornerRadius: 8))
          }
          .accessibilityLabel("关闭设置")
        }
        .padding(.horizontal, 18)
        .frame(height: 50)
        .overlay(alignment: .bottom) {
          Rectangle().fill(palette.line).frame(height: 1)
        }

        ScrollView {
          pane
            .padding(18)
        }
      }
    }
    .frame(width: min(680, size.width - 48), height: min(470, size.height - 56))
    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    .overlay(
      RoundedRectangle(cornerRadius: 18)
        .stroke(palette.line, lineWidth: 1)
    )
    .shadow(color: .black.opacity(0.55), radius: 32, y: 12)
  }

  @ViewBuilder
  private var pane: some View {
    switch selection {
    case .general:
      GeneralSettingsPane(account: $account, avatar: $avatar, onLogin: onLogin)
    case .appearance:
      AppearanceSettingsPane(onAdjustPosition: onAdjustPosition)
    case .shortcuts:
      ShortcutsPane()
    case .about:
      AboutPane()
    }
  }
}
