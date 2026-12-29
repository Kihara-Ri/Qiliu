import SwiftUI

/// 头像和宫格里没有地方放按钮：长按收藏 / 取消收藏、开关开播提醒。
struct SourceQuickActions: ViewModifier {
  @EnvironmentObject var model: Playback
  @EnvironmentObject var liveAlerts: LiveNotificationMonitor
  let source: Source
  var onManage: (() -> Void)? = nil

  func body(content: Content) -> some View {
    content.contextMenu {
      if let onManage {
        Button(action: onManage) { Label("管理自定义频道", systemImage: "slider.horizontal.3") }
      } else {
        let saved = model.favorites.contains { $0.id == source.id }
        Button { model.toggle(source) } label: {
          Label(saved ? "取消收藏" : "收藏", systemImage: saved ? "bookmark.slash" : "bookmark")
        }
      }
      if LiveNotificationMonitor.supports(source) {
        let subscribed = liveAlerts.isSubscribed(source.id)
        Button { liveAlerts.toggle(source) } label: {
          Label(subscribed ? "关闭开播提醒" : "开启开播提醒", systemImage: subscribed ? "bell.slash" : "bell")
        }
      }
    }
  }
}
