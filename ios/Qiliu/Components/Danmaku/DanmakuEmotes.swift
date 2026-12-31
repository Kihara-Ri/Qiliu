import SwiftUI

/// Bilibili 表情图：按需下载一次，缩到文字高度后放进行内。
@MainActor
final class DanmakuEmotes: ObservableObject {
  @Published private var images = [String: UIImage]()
  private var sources = [String: UIImage]()
  private var requested = Set<String>()
  private var height: Double = 0

  func image(for url: String?) -> UIImage? { url.flatMap { images[$0] } }

  func load(_ emotes: [String: String], used texts: [String], height: Double) {
    if height != self.height {
      self.height = height
      images = sources.mapValues { scaled($0) }
    }
    for (code, address) in emotes where !requested.contains(address) && texts.contains(where: { $0.contains(code) }) {
      requested.insert(address)
      guard let url = URL(string: address) else { continue }
      Task {
        guard let data = try? await URLSession.shared.data(from: url).0, data.count < 2_000_000,
          let image = UIImage(data: data), image.size.height > 0
        else { return }
        sources[address] = image
        images[address] = scaled(image)
      }
    }
  }

  private func scaled(_ image: UIImage) -> UIImage {
    let target = CGSize(width: image.size.width * height / image.size.height, height: height)
    return UIGraphicsImageRenderer(size: target).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
  }
}
