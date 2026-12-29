import SwiftUI

/// Shared native controls for iPhone's Form and iPad's settings card.
struct LiveAlertSettings: View {
  @EnvironmentObject var liveAlerts: LiveNotificationMonitor
  @Environment(\.qiliuPalette) var palette
  @Environment(\.openURL) var openURL
  @State private var serverAddress = ""
  @State private var pairingCode = ""
  @State private var rePair = false

  private var systemStatus: String {
    switch liveAlerts.permission {
    case .notDetermined: return "尚未授权"
    case .denied: return "已关闭"
    case .provisional: return "静默送达"
    case .authorized, .ephemeral:
      return liveAlerts.bannersAllowed ? "已允许" : "仅通知中心"
    @unknown default: return "未知"
    }
  }

  var body: some View {
    Toggle("开播提醒", isOn: Binding(
      get: { liveAlerts.enabled }, set: { liveAlerts.setEnabled($0) }))
      .accessibilityIdentifier("liveAlertsEnabled")

    LabeledContent("已订阅主播", value: "\(liveAlerts.subscriptions.count) 位")
      .accessibilityLabel("已订阅主播")
      .accessibilityValue("\(liveAlerts.subscriptions.count) 位")
      .accessibilityIdentifier("liveAlertsCount")

    if !liveAlerts.remotePaired && liveAlerts.enabled && !liveAlerts.subscriptions.isEmpty {
      LabeledContent("系统通知权限", value: systemStatus)
      LabeledContent("本机后台刷新", value: liveAlerts.backgroundAvailable ? "可用" : "不可用")
      if liveAlerts.permission == .notDetermined {
        Button("允许通知") { Task { await liveAlerts.requestPermissionIfNeeded() } }
      } else if !liveAlerts.authorized || !liveAlerts.bannersAllowed || !liveAlerts.backgroundAvailable {
        Button("前往系统设置") {
          if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
      }
    }

    Text("点亮主播旁的小铃铛，即可单独订阅；收藏和订阅互不影响。首次查询不会补发已经开播的提醒。")
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
    Text(liveAlerts.remotePaired
      ? "配对后由服务器持续检测并发送 Web Push，不需要栖流保持运行。开播提醒仅限已同步订阅，送达取决于系统通知权限和网络。"
      : "栖流打开时约每 90 秒查询一次；后台刷新由 iOS 调度，可能延迟或漏检。强制退出后需重新打开栖流，才可恢复检查。")
      .font(.caption)
      .foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)

    LabeledContent("服务器推送", value: liveAlerts.remotePaired
      ? (liveAlerts.remoteReady ? "已连接" : "等待通知伴侣") : "未配对")
    if liveAlerts.remoteSyncing {
      HStack { ProgressView(); Text("同步中…").font(.caption) }
    }
    if let error = liveAlerts.remoteError {
      Text("同步未完成：\(error)").foregroundStyle(palette.danger)
        .font(.caption).fixedSize(horizontal: false, vertical: true)
    }
    if liveAlerts.remotePaired {
      LabeledContent("服务器已同步", value: liveAlerts.remoteSyncedCount.map { "\($0) 位" } ?? "等待同步")
      Button("重新同步") { Task { await liveAlerts.syncRemote() } }
        .disabled(liveAlerts.remoteSyncing)
      if let url = liveAlerts.remoteURL {
        Button("打开通知伴侣") { openURL(url) }
      }
      Button("重新配对") { rePair.toggle() }
      Text("在 Safari 中将通知伴侣添加到主屏幕，打开后连接并启用通知。本机后台刷新状态不影响服务器推送。")
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    if !liveAlerts.remotePaired || rePair {
      Text("也可以在通知伴侣中点「连接原生栖流」，自动配对并同步主播。")
        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      TextField("HTTPS 通知服务地址", text: $serverAddress)
        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        .onAppear { if serverAddress.isEmpty { serverAddress = liveAlerts.remoteDefaultURL } }
      SecureField("一次性配对码", text: $pairingCode)
        .textInputAutocapitalization(.characters).autocorrectionDisabled()
      Button("连接服务器") {
        Task {
          await liveAlerts.pairRemote(address: serverAddress, code: pairingCode)
          if liveAlerts.remotePaired && liveAlerts.remoteError == nil {
            pairingCode = ""; rePair = false
          }
        }
      }
      .disabled(pairingCode.isEmpty || serverAddress.isEmpty || liveAlerts.remoteSyncing)
    }

    ForEach(liveAlerts.subscriptions) { source in
      HStack(spacing: 10) {
        SourceAvatar(source: source, size: 30)
        VStack(alignment: .leading, spacing: 2) {
          Text(source.displayTitle).font(.subheadline).lineLimit(1)
          Text(source.platformName).font(.caption).foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        LiveAlertBell(source: source)
      }
    }
  }
}
