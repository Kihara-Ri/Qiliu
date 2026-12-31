import SwiftUI

/// iPhone 的设置：系统表单，以底部弹层出现。配色直接读偏好，切换后弹层自己也立即换色。
struct PhoneSettingsSheet: View {
  @EnvironmentObject var model: Playback
  @AppStorage("ice") var ice = false
  @AppStorage("danmaku") var danmaku = true
  @Binding var account: String
  @Binding var avatar: URL?
  @Binding var showLogin: Bool
  let onDone: () -> Void

  private var palette: QiliuPalette { QiliuPalette(ice: ice) }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          AccountRow(account: $account, avatar: $avatar, style: .form) { showLogin = true }
        } header: {
          Text("账号")
        } footer: {
          Text("登录后使用账号可用的最高画质，支持直接跳转本机哔哩哔哩确认授权。")
        }

        Section("播放") {
          Toggle("启动时继续播放", isOn: $model.resume)
        }

        Section {
          Toggle("弹幕记录", isOn: $danmaku)
        } footer: {
          Text("看虎牙、Bilibili、斗鱼、Twitch 直播时在后台接收弹幕，点控制条的按钮才显示。只在内存里保留 3 分钟；关闭后不再接收。")
        }

        Section("主播通知") {
          LiveAlertSettings()
        }

        Section("外观") {
          Picker("主题配色", selection: $ice) {
            Text("暖色").tag(false)
            Text("冰蓝").tag(true)
          }
          .pickerStyle(.segmented)
        }

        Section("关于") {
          LabeledContent("版本", value: "Qiliu \(AppInfo.version)")
          LabeledContent("开源协议", value: "AGPL-3.0-only")
          NavigationLink("使用说明") {
            List {
              ForEach(UsageNote.all) { note in
                Section(note.title) {
                  Text(note.body)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
              }
            }
            .scrollContentBackground(.hidden)
            .background(palette.ground)
            .navigationTitle("使用说明")
            .navigationBarTitleDisplayMode(.inline)
          }
        }
      }
      .scrollContentBackground(.hidden)
      .background(palette.ground)
      .navigationTitle("设置")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("完成", action: onDone)
            .accessibilityLabel("关闭设置")
        }
      }
      .sheet(isPresented: $showLogin) {
        LoginView(account: $account, avatar: $avatar)
          .tint(palette.accent)
          .preferredColorScheme(.dark)
      }
    }
    .tint(palette.accent)
    .environment(\.qiliuPalette, palette)
  }
}
