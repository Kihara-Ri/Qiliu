/// iPad 设置弹窗的四个分页。
enum SettingsTab: String, CaseIterable, Identifiable {
  case general = "常规"
  case appearance = "外观与控制"
  case shortcuts = "快捷键"
  case about = "关于"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .general: "slider.horizontal.3"
    case .appearance: "circle.lefthalf.filled"
    case .shortcuts: "keyboard"
    case .about: "info.circle"
    }
  }
}
