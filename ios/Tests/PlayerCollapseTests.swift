import Foundation

@main
struct PlayerCollapseTests {
  static func main() {
    let full: CGFloat = 226
    let travel = full - PlayerCollapse.barHeight
    var state = PlayerCollapse()
    precondition(!state.isCollapsed && state.stageHeight(full: full) == full && state.videoScale(width: 402) == 1)

    // 跟手：半程时高度在两端之间，松手按预测落点吸附。
    state.drag(by: -travel / 2, travel: travel)
    precondition(state.isDragging && abs(state.progress - 0.5) < 0.001)
    state.drag(by: -travel * 0.25, travel: travel)  // 位移从手势起点算起，不累加
    precondition(abs(state.progress - 0.25) < 0.001)
    state.endDrag(predicted: -travel * 0.3, travel: travel)
    precondition(!state.isDragging && state.progress == 0)

    state.drag(by: -20, travel: travel)
    state.endDrag(predicted: -travel, travel: travel)
    precondition(state.progress == 1 && state.stageHeight(full: full) == PlayerCollapse.barHeight)
    precondition(abs(state.videoScale(width: 402) * 402 - PlayerCollapse.thumbnailWidth) < 0.001)
    precondition(state.stageOpacity == 0 && state.barOpacity == 1)

    // 下拖恢复，超出范围夹在两端。
    state.drag(by: travel * 3, travel: travel)
    precondition(state.progress == 0)
    state.endDrag(predicted: travel * 3, travel: travel)
    precondition(!state.isCollapsed)

    // 画面任何时刻都不超出画面区。
    for step in 0...10 {
      var probe = PlayerCollapse()
      probe.drag(by: -travel * CGFloat(step) / 10, travel: travel)
      let bottom = probe.videoOffset.height + full * probe.videoScale(width: 402)
      precondition(bottom <= probe.stageHeight(full: full) + 0.5)
    }
    print("PlayerCollapse: passed")
  }
}
