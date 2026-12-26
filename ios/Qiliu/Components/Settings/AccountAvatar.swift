import SwiftUI

/// Bilibili 账号头像，未登录或加载失败时显示「B」。
struct AccountAvatar: View {
  @Environment(\.qiliuPalette) var palette
  let url: URL?

  var body: some View {
    ZStack {
      Circle().fill(palette.fillStrong)
      if let url {
        AsyncImage(url: url) { phase in
          switch phase {
          case .success(let image):
            image.resizable().scaledToFill()
          default:
            placeholder
          }
        }
      } else {
        placeholder
      }
    }
    .frame(width: 38, height: 38)
    .clipShape(Circle())
    .overlay(Circle().stroke(palette.line, lineWidth: 1))
  }

  private var placeholder: some View {
    Text("B").font(.subheadline.weight(.semibold))
  }
}
