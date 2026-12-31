import SwiftUI

/// iPad 设置「快捷键」：外接键盘可用的按键。
struct ShortcutsPane: View {
  @Environment(\.qiliuPalette) var palette

  private let shortcuts: [(String, [String])] = [
    ("暂停 / 继续播放", ["Space"]),
    ("静音 / 取消静音", ["M"]),
    ("调节音量", ["↑", "↓"]),
    ("打开 / 关闭选台列表", ["I"]),
    ("打开 / 关闭设置", [","]),
    ("查看 / 收起弹幕记录", ["C"]),
    ("搜索或粘贴链接", ["⌘", "L"]),
    ("返回或关闭弹窗", ["Esc"]),
  ]

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 2), spacing: 8) {
        ForEach(shortcuts, id: \.0) { item in
          HStack {
            Text(item.0).font(.subheadline)
            Spacer()
            HStack(spacing: 4) {
              ForEach(item.1, id: \.self) { key in
                Text(key)
                  .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                  .padding(.horizontal, 7)
                  .frame(minWidth: 24, minHeight: 24)
                  .background(palette.fillStrong, in: RoundedRectangle(cornerRadius: 6))
                  .overlay(
                    RoundedRectangle(cornerRadius: 6)
                      .stroke(palette.line, lineWidth: 1)
                  )
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 10))
          .overlay(
            RoundedRectangle(cornerRadius: 10)
              .stroke(palette.line, lineWidth: 1)
          )
        }
      }
      Text("外接键盘支持以上快捷键；轻点视频画面可唤出或收起控制条。")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
  }
}
