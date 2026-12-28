import SwiftUI

/// 栖流的配色令牌，App 与实况活动（灵动岛、锁屏）共用。
///
/// 数值与桌面端 `src/watch-panel.css` 的变量一一对应，改色时两端一起改。
/// 颜色只表达含义：`live` 表示直播间已开播，`accent` 表示正在看、已收藏或主要操作，
/// `danger` 表示失败。其余都是中性色，暖色与冰蓝只微调底色的冷暖。
struct QiliuPalette: Equatable {
  /// `false` 为暖瓷，`true` 为冰蓝。对应偏好键 `ice`。
  let ice: Bool

  init(ice: Bool) {
    self.ice = ice
  }

  // MARK: 强调色

  /// 正在看、已收藏、主要按钮。桌面 `--accent`。
  var accent: Color { ice ? Color(qiliuHex: 0x93D5FF) : Color(qiliuHex: 0xFFB58A) }
  /// 强调色按钮上的文字与图标。桌面 `--on-accent`。
  var onAccent: Color { ice ? Color(qiliuHex: 0x0C2233) : Color(qiliuHex: 0x2A1710) }
  /// 当前项的底色。桌面 `--accent-soft`。
  var accentSoft: Color { ice ? Color(qiliuHex: 0x263C4E) : Color(qiliuHex: 0x4A332A) }

  // MARK: 底色（由深到浅）

  /// 视频以外最底层的底色，如竖屏选台区。桌面 `--ground`。
  var ground: Color { ice ? Color(qiliuHex: 0x0F1319) : Color(qiliuHex: 0x121316) }
  /// 面板与信息栏。桌面 `--panel`。
  var panel: Color { ice ? Color(qiliuHex: 0x181D24) : Color(qiliuHex: 0x1B1C1F) }
  /// 面板上再抬高一层的元素。桌面 `--panel-raised`。
  var panelRaised: Color { ice ? Color(qiliuHex: 0x29303A) : Color(qiliuHex: 0x2C2D31) }

  // MARK: 文字

  /// 主要文字，带一点暖的白。桌面 `--ink`。
  var ink: Color { Color(qiliuHex: 0xF4F2EF) }
  /// 次要文字。桌面 `--muted`。
  var muted: Color { Color(qiliuHex: 0xB4B3B1) }

  // MARK: 叠加层（半透明，叠在任意底色上）

  /// 卡片的极淡底。
  var fillSubtle: Color { Color.white.opacity(0.04) }
  /// 输入框、按钮、头像占位。桌面 `--fill`。
  var fill: Color { Color.white.opacity(0.07) }
  /// 选中的分段、按下态。桌面 `--fill-strong`。
  var fillStrong: Color { Color.white.opacity(0.13) }
  /// 描边与分隔线。桌面 `--line`。
  var line: Color { Color.white.opacity(0.11) }

  // MARK: 画面上的浮层（HUD）

  /// 叠在毛玻璃上的深色底，让控制条在亮画面上也看得清。
  var hudTint: Color { ground.opacity(0.62) }
  /// 画面底部遮罩最深处的黑色不透明度。
  var hudScrimBottom: Double { 0.72 }
  /// 画面顶部遮罩最深处的黑色不透明度。
  var hudScrimTop: Double { 0.56 }

  // MARK: 含义色

  /// 已开播。桌面 `--live`。
  var live: Color { Color(qiliuHex: 0x5FD39A) }
  /// 连接失败、输入错误。桌面 `--danger`。
  var danger: Color { Color(qiliuHex: 0xFFADAE) }
}

extension Color {
  /// 以 0xRRGGBB 构造 sRGB 颜色。加前缀避免和其他库的 `init(hex:)` 冲突。
  init(qiliuHex hex: UInt32, opacity: Double = 1) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      opacity: opacity
    )
  }
}

// MARK: - 环境传递

private struct QiliuPaletteKey: EnvironmentKey {
  static let defaultValue = QiliuPalette(ice: false)
}

extension EnvironmentValues {
  /// 当前配色。根视图按偏好 `ice` 注入，组件用 `@Environment(\.qiliuPalette)` 读取。
  var qiliuPalette: QiliuPalette {
    get { self[QiliuPaletteKey.self] }
    set { self[QiliuPaletteKey.self] = newValue }
  }
}
