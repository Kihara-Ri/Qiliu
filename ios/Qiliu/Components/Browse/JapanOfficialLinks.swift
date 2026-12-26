import SwiftUI

/// Official viewing entrances are pages, never advertised as native HLS streams.
struct JapanOfficialLinks: View {
  @Environment(\.qiliuPalette) var palette
  let showDetails: Bool
  @State private var expanded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Button {
        withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
      } label: {
        HStack(spacing: 6) {
          Text("日本   官方观看")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(palette.ink)
        Spacer()
        Text("外部网页 / 官方播放器")
          .font(.caption2)
          .foregroundStyle(palette.muted)
          Image(systemName: expanded ? "chevron.up" : "chevron.down")
            .font(.caption2).foregroundStyle(palette.muted)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("japanOfficialDisclosure")
      if expanded {
        Text("按官方直播时段观看，可能需要地区权限或登录。以下入口不是 24 小时电视直链。")
        .font(.caption)
        .foregroundStyle(palette.muted)
        .fixedSize(horizontal: false, vertical: true)
      official("テレビ東京", subtitle: "官方实时配信说明与节目表", url: "https://www.tv-tokyo.co.jp/tx-realtime/")
      Divider()
      official("TVer 民放五大台", subtitle: "日本テレビ、テレビ朝日、TBS、テレビ東京、フジテレビ",
        url: "https://tver.jp/live")
      Divider()
        official("TOKYO MX", subtitle: "官方配信列表，部分新闻与节目",
          url: "https://s.mxtv.jp/stream/")
        Divider()
        official("ウェザーニュース LiVE", subtitle: "官方 24 小时天气与防灾直播",
          url: "https://weathernews.jp/wnl/")
        Divider()
        official("NHK WORLD-JAPAN", subtitle: "国际版英语节目，官方免费 App；并非国内 NHK 総合",
          url: "https://apps.apple.com/jp/app/nhk-world-japan/id350732480")
      }
    }
    .onAppear { expanded = showDetails }
    .onChange(of: showDetails) { _, value in expanded = value }
    .padding(12)
    .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.line, lineWidth: 1))
    .padding(.bottom, 8)
  }

  private func official(_ title: String, subtitle: String, url: String) -> some View {
    Link(destination: URL(string: url)!) {
      HStack(spacing: 10) {
        Image(systemName: "play.rectangle")
          .font(.system(size: 17, weight: .medium))
          .foregroundStyle(palette.accent)
          .frame(width: 32, height: 36)
          .background(palette.accentSoft, in: RoundedRectangle(cornerRadius: 8))
        VStack(alignment: .leading, spacing: 3) {
          Text(title).font(.subheadline.weight(.medium)).foregroundStyle(palette.ink)
          Text(subtitle).font(.caption).foregroundStyle(palette.muted)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 4)
        Image(systemName: "arrow.up.right.square").font(.footnote).foregroundStyle(palette.accent)
      }
      .frame(minHeight: 48)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityHint("在系统浏览器或官方应用打开")
  }
}
