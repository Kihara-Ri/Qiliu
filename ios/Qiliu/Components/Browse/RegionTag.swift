import SwiftUI

/// 常用地区的小标签（CN、JP）。读屏时念完整地区名。
struct RegionTag: View {
  @Environment(\.qiliuPalette) var palette
  let code: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(code)
        .font(.system(size: 12, weight: .semibold, design: .monospaced))
        .foregroundStyle(palette.ink)
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(palette.fill, in: Capsule())
        .frame(minWidth: 36, minHeight: 36)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(TVDirectoryCatalog.regionName(code))
    .accessibilityIdentifier(code == "JP" ? "japanCountryFilter" : "tvCountry-\(code)")
  }
}
