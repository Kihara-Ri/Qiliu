import SwiftUI

/// iPad 设置「关于」：版本、协议与使用说明。
struct AboutPane: View {
  @Environment(\.qiliuPalette) var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      SettingCard {
        HStack(spacing: 12) {
          Image(systemName: "viewfinder.circle.fill")
            .font(.system(size: 32))
            .foregroundStyle(palette.accent)
          VStack(alignment: .leading, spacing: 2) {
            Text("栖流").font(.headline)
            HStack(spacing: 10) {
              Text("Qiliu \(AppInfo.version)")
              Text("AGPL-3.0-only")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
          }
        }
      }

      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 2), spacing: 10) {
        ForEach(UsageNote.all) { note in
          SettingCard {
            Text(note.title).font(.subheadline.weight(.semibold))
            Text(note.body).font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    }
  }
}
