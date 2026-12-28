/// 「使用说明 / 关于」里的说明段落，iPhone 表单与 iPad 弹窗共用。
struct UsageNote: Identifiable {
  let title: String
  let body: String
  var id: String { title }

  static let all = [
    UsageNote(title: "画质与线路", body: "优先自动选择可用清晰度与当前线路，网络波动时自动重连并在连续失败后换线。"),
    UsageNote(title: "电视频道", body: "公开目录来自 iptv-org，部分频道存在地区限制，无法播放时可尝试切换线路。"),
    UsageNote(title: "主播开播提醒", body: "订阅铃铛与收藏互不影响。初次查询只记住当前状态，之后检测到未开播变为开播才提醒。后台刷新由 iOS 调度，不保证实时通知。"),
    UsageNote(title: "数据与隐私", body: "收藏仅保存在本机，Bilibili 登录凭据单独存放在系统安全钥匙串中。"),
  ]
}
