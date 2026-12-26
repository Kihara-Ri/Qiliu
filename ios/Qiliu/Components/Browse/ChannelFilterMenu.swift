import SwiftUI

/// 电视目录的一个筛选下拉（地区、语言或分类）。地区和语言代码显示为本地化名称。
struct ChannelFilterMenu: View {
  @Environment(\.qiliuPalette) var palette
  enum Kind: String {
    case country = "地区"
    case language = "语言"
    case category = "分类"
  }

  let kind: Kind
  let values: [String]
  @Binding var selection: String

  private func name(_ value: String) -> String {
    switch kind {
    case .country: Locale.current.localizedString(forRegionCode: value) ?? value
    case .language: Locale.current.localizedString(forLanguageCode: value) ?? value
    case .category: value
    }
  }

  var body: some View {
    Menu {
      Picker(kind.rawValue, selection: $selection) {
        Text("全部" + kind.rawValue).tag("")
        ForEach(Set(values).sorted(), id: \.self) { value in
          Text(name(value)).tag(value)
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(selection.isEmpty ? "全部" + kind.rawValue : name(selection))
          .lineLimit(1)
        Image(systemName: "chevron.down").font(.system(size: 10))
      }
      .font(.caption.weight(.medium))
      .padding(.horizontal, 10)
      .frame(height: 34)
      .background(palette.fill, in: RoundedRectangle(cornerRadius: 8))
    }
    .foregroundStyle(.primary)
  }
}
