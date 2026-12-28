import SwiftUI

/// 搜索主播、频道或粘贴直播间链接的输入框，带清除和系统粘贴按钮。
struct SearchField: View {
  @Environment(\.qiliuPalette) var palette
  @Environment(\.quietMarks) var quiet
  @Binding var text: String
  var focus: FocusState<Bool>.Binding
  let density: SurfaceDensity
  /// 侧栏收起时只显示文字，不挂载 TextField，避免隐藏的输入框抢焦点。
  var isEditable = true
  let onSubmit: () -> Void
  /// 清除或粘贴后调用，用于清掉上一次的错误提示。
  let onReset: () -> Void

  private var roomy: Bool { density == .roomy }
  private var prompt: String { roomy ? "粘贴直播间链接，或搜索频道" : "搜索主播、频道，或粘贴链接" }

  var body: some View {
    HStack(spacing: roomy ? 10 : 8) {
      Image(systemName: "magnifyingglass")
        .font(roomy ? .body : .footnote)
        .foregroundStyle(.secondary)
      if isEditable {
        TextField(prompt, text: $text)
          .focused(focus)
          .keyboardType(roomy ? .URL : .default)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .submitLabel(roomy ? .go : .search)
          .onSubmit(onSubmit)
          .accessibilityIdentifier(roomy ? "lobby-search" : "address")
      } else {
        Text(text.isEmpty ? prompt : text)
          .foregroundStyle(text.isEmpty ? .secondary : .primary)
          .lineLimit(1)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      if !text.isEmpty {
        Button {
          text = ""
          onReset()
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
        .accessibilityLabel("清除")
      }
      PasteButton(payloadType: String.self) { strings in
        text = strings.first ?? ""
        onReset()
      }
      .labelStyle(.iconOnly)
      .tint(quiet ? palette.fillStrong : palette.accent)
    }
    .padding(.horizontal, roomy ? 14 : 12)
    .frame(height: roomy ? 50 : 44)
    .background(palette.fill, in: RoundedRectangle(cornerRadius: roomy ? 14 : 12))
    .overlay(
      RoundedRectangle(cornerRadius: roomy ? 14 : 12)
        .stroke(roomy ? palette.line : Color.clear, lineWidth: 1)
    )
  }
}
