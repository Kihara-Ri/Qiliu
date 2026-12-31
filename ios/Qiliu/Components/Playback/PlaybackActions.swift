/// 控制条按钮触发的操作，由 Viewer 提供，竖屏与横屏控制条共用。
struct PlaybackActions {
  let togglePlay: () -> Void
  let toggleMute: () -> Void
  let toggleStats: () -> Void
  /// nil 表示当前直播没有弹幕可看。
  let toggleDanmaku: (() -> Void)?
  let danmakuOpen: Bool
  let reconnect: () -> Void
}
