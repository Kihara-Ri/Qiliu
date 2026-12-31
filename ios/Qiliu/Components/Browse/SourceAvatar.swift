import SwiftUI

/// 主播头像或频道台标。主播为圆形、台标为圆角方形（播放页的台标也用圆形）；没有图时显示首字或电视图标。
struct SourceAvatar: View {
  @Environment(\.qiliuPalette) var palette
  let source: Source
  let size: CGFloat
  var round = false
  @State private var televisionImage: UIImage?
  @State private var loadedLogoURL: URL?

  var body: some View {
    let tv = source.isTelevision
    let corner: CGFloat = tv && !round ? size * 0.25 : size / 2
    ZStack {
      RoundedRectangle(cornerRadius: corner)
        .fill(tv ? palette.fill : palette.fillStrong)
      if tv {
        if let televisionImage {
          Image(uiImage: televisionImage)
            .resizable().scaledToFit().padding(size * (round ? 0.17 : 0.10))
        } else {
          fallback(tv: true)
        }
      } else if let url = source.avatar {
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
    .task(id: source.id + (source.avatar?.absoluteString ?? "")) {
      guard tv else { return }
      #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTest"),
          (ProcessInfo.processInfo.arguments.contains("-tvDiagnosticsFixture") ||
            ProcessInfo.processInfo.arguments.contains("-tvNavigationFixture")) { return }
      #endif
      let channel = ChannelLogoSelection.catalogID(source.id)
      var url = source.avatar ?? channel.flatMap { ChannelLogoSelection.builtin[$0] }
      if url == nil, let channel { url = await ChannelLogoIndex.shared.logos()[channel] }
      if let url, !Task.isCancelled {
        if loadedLogoURL == url, televisionImage != nil { return }
        televisionImage = nil
        loadedLogoURL = url
        let image = await ChannelLogoImageStore.shared.image(url)
        if !Task.isCancelled { televisionImage = image }
      } else if !Task.isCancelled {
        televisionImage = nil
        loadedLogoURL = nil
      }
    }
    .clipShape(RoundedRectangle(cornerRadius: corner))
    .overlay(
      RoundedRectangle(cornerRadius: corner)
        .stroke(palette.line, lineWidth: 1)
    )
  }

  @ViewBuilder
  private func fallback(tv: Bool) -> some View {
    if tv {
      VStack(spacing: 1) {
        Image(systemName: "tv")
          .font(.system(size: size * 0.38))
        if let region = source.country, size >= 34 {
          Text(region).font(.system(size: 8, weight: .medium, design: .monospaced))
        }
      }
      .foregroundStyle(.secondary)
    } else {
      Text(String(source.displayTitle.prefix(1)))
        .font(.system(size: size * 0.4, weight: .semibold))
        .foregroundStyle(palette.ink)
    }
  }
}
