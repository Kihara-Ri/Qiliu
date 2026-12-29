import SwiftUI

/// Bell and bookmark intentionally have different data and actions.
struct LiveAlertBell: View {
  @EnvironmentObject var liveAlerts: LiveNotificationMonitor
  @Environment(\.qiliuPalette) var palette
  @Environment(\.quietMarks) var quiet
  let source: Source

  private var subscribed: Bool { liveAlerts.isSubscribed(source.id) }

  var body: some View {
    if LiveNotificationMonitor.supports(source) {
      Button {
        liveAlerts.toggle(source)
      } label: {
        Image(systemName: subscribed ? "bell.fill" : "bell")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(subscribed && liveAlerts.enabled && liveAlerts.deliveryAuthorized ? (quiet ? palette.ink : palette.accent) : palette.muted)
          .contentTransition(.symbolEffect(.replace))
          .frame(width: 44, height: 44)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(subscribed ? "关闭开播提醒" : "开启开播提醒")
      .accessibilityValue(source.displayTitle + (subscribed ? "，已订阅" : "，未订阅"))
      .accessibilityHint(subscribed ? "取消此主播的通知，不影响收藏" : "仅订阅此主播的通知，不影响收藏")
      .accessibilityIdentifier("liveAlertBell")
    }
  }
}
