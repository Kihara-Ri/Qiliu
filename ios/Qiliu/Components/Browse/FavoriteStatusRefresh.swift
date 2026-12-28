import SwiftUI

/// 可见的收藏每 90 秒查一次开播状态，列表行和头像共用。
struct FavoriteStatusRefresh: ViewModifier {
  @EnvironmentObject var model: Playback
  let source: Source
  let active: Bool

  func body(content: Content) -> some View {
    content.task(id: active) {
      while active && !Task.isCancelled {
        await model.refreshFavorite(source)
        do { try await Task.sleep(for: .seconds(90)) } catch { return }
      }
    }
  }
}
