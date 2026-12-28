import Foundation

/// 竖屏画面的收起进度：0 是完整的 16:9 画面，1 是顶部迷你播放条。
/// 拖动时跟手，松手按预测落点吸附到两端之一。只做几何计算，不依赖界面框架。
struct PlayerCollapse: Equatable {
  static let barHeight: CGFloat = 72
  static let thumbnailWidth: CGFloat = 100
  static let thumbnailOrigin = CGPoint(x: 12, y: 8)

  private(set) var progress: CGFloat = 0
  private var dragStart: CGFloat?

  var isCollapsed: Bool { progress >= 0.5 }
  var isDragging: Bool { dragStart != nil }

  /// translation 向下为正；travel 是画面从完整到迷你条缩短的高度。
  mutating func drag(by translation: CGFloat, travel: CGFloat) {
    let start = dragStart ?? progress
    dragStart = start
    progress = Self.clamp(start - translation / max(travel, 1))
  }

  mutating func endDrag(predicted translation: CGFloat, travel: CGFloat) {
    let start = dragStart ?? progress
    set(collapsed: start - translation / max(travel, 1) >= 0.5)
  }

  mutating func set(collapsed: Bool) {
    dragStart = nil
    progress = collapsed ? 1 : 0
  }

  func stageHeight(full: CGFloat) -> CGFloat { full + (Self.barHeight - full) * progress }
  func videoScale(width: CGFloat) -> CGFloat {
    1 + (Self.thumbnailWidth / max(width, 1) - 1) * progress
  }
  var videoOffset: CGSize {
    CGSize(width: Self.thumbnailOrigin.x * progress, height: Self.thumbnailOrigin.y * progress)
  }
  /// 画面上的控件在收起的前段淡出，迷你条在后段淡入。
  var stageOpacity: Double { Double(Self.clamp(1 - progress * 2.5)) }
  var barOpacity: Double { Double(Self.clamp(progress * 2 - 1)) }

  private static func clamp(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
}
