/// 同一组件放在首页（宽松）还是选台面板（紧凑）。
enum SurfaceDensity {
  /// 横屏与 iPad 首页：更高的输入框、更大的间距。
  case roomy
  /// 竖屏选台区与横屏侧栏。
  case compact
}
