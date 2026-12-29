import SwiftUI

/// iPad 设置「常规」：账号与启动时继续播放。
struct GeneralSettingsPane: View {
  @EnvironmentObject var model: Playback
  @Binding var account: String
  @Binding var avatar: URL?
  let onLogin: () -> Void

  var body: some View {
    VStack(spacing: 12) {
      SettingCard {
        AccountRow(account: $account, avatar: $avatar, style: .card, onLogin: onLogin)
        Text("登录后使用账号可用的最高画质，凭据只保存在当前设备钥匙串中。")
          .font(.caption)
          .foregroundStyle(.secondary)
      }

      SettingCard {
        LiveAlertSettings()
      }

      SettingCard {
        Toggle(isOn: $model.resume) {
          VStack(alignment: .leading, spacing: 2) {
            Text("启动时继续播放").font(.subheadline.weight(.semibold))
            Text("打开应用时自动恢复上次观看的直播间或频道").font(.caption).foregroundStyle(.secondary)
          }
        }
      }
    }
  }
}
