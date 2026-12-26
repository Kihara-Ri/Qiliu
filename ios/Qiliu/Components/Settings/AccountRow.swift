import SwiftUI

/// Bilibili 账号：头像、昵称、登录或退出。iPhone 表单（form）和 iPad 卡片（card）共用。
/// 退出只删除本机钥匙串里的登录。
struct AccountRow: View {
  enum Style {
    case form, card
  }

  @Binding var account: String
  @Binding var avatar: URL?
  let style: Style
  let onLogin: () -> Void

  var body: some View {
    HStack(spacing: 12) {
      AccountAvatar(url: avatar)
      VStack(alignment: .leading, spacing: 2) {
        Text("Bilibili 账号")
          .font(style == .form ? .body.weight(.medium) : .subheadline.weight(.semibold))
        Text(account.isEmpty ? "未登录" : account)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      Spacer()
      if account.isEmpty {
        Button("登录", action: onLogin)
          .buttonStyle(.bordered)
          .accessibilityIdentifier("login")
      } else {
        Button("退出登录", role: .destructive, action: logout)
          .buttonStyle(.bordered)
      }
    }
  }

  private func logout() {
    do {
      try BiliSession.logout()
      account = ""
      avatar = nil
    } catch {
      account = error.localizedDescription
    }
  }
}
