import SwiftUI

/// 主播头像或频道台标。主播为圆形、台标为圆角方形；没有图时显示首字或电视图标。
struct SourceAvatar: View {
  @Environment(\.qiliuPalette) var palette
  let source: Source
  let size: CGFloat

  var body: some View {
    let tv = source.isTelevision
    let corner: CGFloat = tv ? size * 0.25 : size / 2
    ZStack {
      RoundedRectangle(cornerRadius: corner)
        .fill(tv ? palette.fill : palette.fillStrong)
      if let url = source.avatar {
        AsyncImage(url: url) { phase in
          switch phase {
          case .success(let image):
            if tv {
              image.resizable().scaledToFit().padding(size * 0.12)
            } else {
              image.resizable().scaledToFill()
            }
          default:
            fallback(tv: tv)
          }
        }
      } else {
        fallback(tv: tv)
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: corner))
    .overlay(
      RoundedRectangle(cornerRadius: corner)
        .stroke(palette.line, lineWidth: 1)
    )
  }

  @ViewBuilder
  private func fallback(tv: Bool) -> some View {
    if tv {
      Image(systemName: "tv")
        .font(.system(size: size * 0.42))
        .foregroundStyle(.secondary)
    } else {
      Text(String(source.displayTitle.prefix(1)))
        .font(.system(size: size * 0.4, weight: .semibold))
        .foregroundStyle(palette.ink)
    }
  }
}
