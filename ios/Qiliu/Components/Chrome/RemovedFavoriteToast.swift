import SwiftUI

/// 取消收藏后的短提示，几秒内可以撤销。
struct RemovedFavoriteToast: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  @Environment(\.accessibilityVoiceOverEnabled) var voiceOver

  var body: some View {
    ZStack {
      if let removed = model.removedFavorite {
        HStack(spacing: 14) {
          Text("已取消收藏「\(removed.source.displayTitle)」").lineLimit(1)
          Button("撤销") { model.undoRemoveFavorite() }
            .fontWeight(.semibold)
            .accessibilityIdentifier("undoFavorite")
        }
        .font(.system(size: 14))
        .foregroundStyle(palette.ground)
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .background(palette.ink, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .task(id: removed.source.id) {
          // 旁白用户需要更多时间找到按钮。
          guard !voiceOver else { return }
          do { try await Task.sleep(for: .seconds(5)) } catch { return }
          model.dismissRemovedFavorite()
        }
      }
    }
    .animation(reduced ? nil : .smooth(duration: 0.25), value: model.removedFavorite?.source.id)
  }
}
