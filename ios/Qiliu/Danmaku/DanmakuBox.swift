import CoreGraphics

/// 弹幕小窗的位置和大小，纯计算。
struct DanmakuBox: Equatable {
  static let minWidth = 220.0, minHeight = 140.0, edge = 8.0
  var right, top, width, height: Double

  /// 整个窗口留在区域里，只有区域比它小时才缩小。
  func fitted(in area: CGSize) -> DanmakuBox {
    let width = min(max(width, Self.minWidth), max(Self.minWidth, area.width - Self.edge * 2))
    let height = min(max(height, Self.minHeight), max(Self.minHeight, area.height - Self.edge * 2))
    return DanmakuBox(
      right: min(max(right, Self.edge), max(Self.edge, area.width - width - Self.edge)),
      top: min(max(top, Self.edge), max(Self.edge, area.height - height - Self.edge)),
      width: width, height: height)
  }

  /// 移动时整体平移；改大小时左边不动，右下角跟手。
  func changed(by move: CGSize, resize: Bool, in area: CGSize) -> DanmakuBox {
    guard resize else {
      return DanmakuBox(right: right - move.width, top: top + move.height, width: width, height: height)
        .fitted(in: area)
    }
    let left = area.width - right - width
    let nextWidth = min(max(width + move.width, Self.minWidth), max(Self.minWidth, area.width - left - Self.edge))
    let nextHeight = min(max(height + move.height, Self.minHeight), max(Self.minHeight, area.height - top - Self.edge))
    return DanmakuBox(right: right + width - nextWidth, top: top, width: nextWidth, height: nextHeight)
  }
}
