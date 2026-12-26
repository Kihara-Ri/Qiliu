import Foundation

enum AppInfo {
  /// Info.plist 中的版本号。
  static var version: String {
    Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.5.5"
  }
}
