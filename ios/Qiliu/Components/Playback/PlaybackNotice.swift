import SwiftUI

/// 画面中央的连接中 / 连接失败提示。compact 用于竖屏 16:9 画面区。
struct PlaybackNotice: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  let compact: Bool
  /// 失败时「看别的」；为空则不显示（竖屏下方已经是选台列表）。
  var onBrowse: (() -> Void)? = nil

  var body: some View {
    ZStack {
      RadialGradient(
        colors: [(model.failed ? palette.danger : palette.accent).opacity(0.12), Color.clear],
        center: .center,
        startRadius: 8,
        endRadius: compact ? 140 : 240
      )

      VStack(spacing: compact ? 6 : 12) {
        ZStack {
          OrbitalRing(
            active: !model.failed && !reduced,
            color: model.failed ? palette.danger.opacity(0.45) : palette.accent
          )
          .frame(width: compact ? (model.failed ? 36 : 52) : 68, height: compact ? (model.failed ? 36 : 52) : 68)
          if let current = model.current {
            SourceAvatar(source: current, size: compact ? (model.failed ? 26 : 40) : 52)
          }
        }

        Text(model.failed ? "连接失败" : "正在连接直播")
          .font(.system(size: compact ? 16 : 20, weight: .semibold))
          .foregroundStyle(palette.ink)

        Text(Self.humanize(model.message))
          .font(.system(size: compact ? 12.5 : 13.5))
          .foregroundStyle(.secondary)
          .multilineTextAlignment(.center)
          .lineLimit(2)
          .frame(maxWidth: 280)

        if !model.failed, let source = model.current, let official = TVCCTVOfficialChannel.forSource(source) {
          Button {
            model.openOfficialTV(official)
          } label: {
            Label("切换官方播放器", systemImage: "play.rectangle")
              .font(.system(size: compact ? 12 : 14, weight: .semibold))
          }
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("switchCCTVOfficial")
        }

        if model.failed, let source = model.current {
          HStack(spacing: compact ? 5 : 10) {
            if model.compatibilityAvailable && TVDirectoryCatalog.isTV(source) {
              Button(model.activeEngine == .compatibility ? "原生重试" : "兼容内核") { model.switchPlaybackEngine() }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(palette.onAccent)
                .accessibilityIdentifier("switchCompatibilityEngine")
              if let official = TVCCTVOfficialChannel.forSource(source) {
                Button("官方播放") { model.openOfficialTV(official) }
                  .buttonStyle(.bordered)
                  .accessibilityIdentifier("switchCCTVOfficial")
              }
            } else if let official = TVCCTVOfficialChannel.forSource(source) {
              Button("官方播放器") { model.openOfficialTV(official) }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(palette.onAccent)
                .accessibilityIdentifier("switchCCTVOfficial")
            } else {
              Button("立即重试") { model.play(source) }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(palette.onAccent)
            }
            Button("线路诊断") { model.diagnosticsOpen = true }
              .buttonStyle(.bordered)
              .accessibilityIdentifier("lineDiagnosis")
            if let onBrowse {
              Button("看别的", action: onBrowse)
                .buttonStyle(.bordered)
            }
          }
          .padding(.top, 2)
        }
      }
      .padding(compact ? 8 : 16)
    }
  }

  /// 把播放器和网络层的英文错误换成一句能看懂的话；认不出的原样显示。
  static func humanize(_ raw: String) -> String {
    if raw.contains("status 403") || raw.localizedCaseInsensitiveContains("forbidden") {
      return "服务器拒绝访问，具体原因请查看线路诊断"
    }
    if raw.contains("status 404") || raw.localizedCaseInsensitiveContains("not found") {
      return "未找到可用播放流，频道可能已失效"
    }
    if raw.localizedCaseInsensitiveContains("timeout") || raw.localizedCaseInsensitiveContains("timed out") {
      return "连接超时，源站响应过慢"
    }
    if raw.localizedCaseInsensitiveContains("network") || raw.contains("status 0") {
      return "当前网络或源站暂时无法连接"
    }
    return raw
  }
}
