import SwiftUI

/// 横屏选台侧栏的开合：按展开比例平移并淡入。Debug 参数 -traceDrawer 记录每帧采样。
struct DrawerMotion: AnimatableModifier {
  var animatableData: CGFloat
  let hidden: CGSize
  func body(content: Content) -> some View {
    let travel = 1 - animatableData
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-traceDrawer") {
        let record = "\(animatableData) \(hidden.width * travel) \(hidden.height * travel)\n"
        let url = URL.documentsDirectory.appending(path: "drawer.txt")
        if let file = try? FileHandle(forWritingTo: url) {
          defer { try? file.close() }
          _ = try? file.seekToEnd()
          try? file.write(contentsOf: Data(record.utf8))
        } else {
          try? record.write(to: url, atomically: true, encoding: .utf8)
        }
      }
    #endif
    return content.offset(x: hidden.width * travel, y: hidden.height * travel)
      .opacity(animatableData)
  }
}
