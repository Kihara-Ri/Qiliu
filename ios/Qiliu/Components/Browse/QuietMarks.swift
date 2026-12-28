import SwiftUI

/// 竖屏选台页把强调色只留给正在看的那一项：收藏、铃铛等标记改用文字色。
private struct QuietMarksKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  var quietMarks: Bool {
    get { self[QuietMarksKey.self] }
    set { self[QuietMarksKey.self] = newValue }
  }
}
