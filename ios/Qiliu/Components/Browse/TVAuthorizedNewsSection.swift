import SwiftUI
import WebKit

/// These are actual embedded video players, not external website links.
struct TVAuthorizedNewsSection: View {
  @EnvironmentObject private var model: Playback
  @Environment(\.qiliuPalette) private var palette
  let entries: [TVAuthorizedNews]
  @State private var selected: TVAuthorizedNews?

  var body: some View {
    if !entries.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        Label("官方新闻直播", systemImage: "play.rectangle")
          .font(.subheadline.weight(.semibold)).foregroundStyle(palette.ink)
          .padding(.horizontal, 4)
        ForEach(entries) { item in
          Button {
            if model.current != nil { model.setPaused(true) }
            selected = item
          } label: {
            HStack(spacing: 10) {
              Image(systemName: "play.rectangle.fill").foregroundStyle(.red)
                .frame(width: 36, height: 36)
              VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.subheadline).foregroundStyle(palette.ink)
                Text("YouTube 官方播放器 · 新闻频道")
                  .font(.caption).foregroundStyle(palette.muted)
              }
              Spacer()
              Image(systemName: "play.fill").font(.caption).foregroundStyle(palette.muted)
            }.padding(.horizontal, 10).frame(minHeight: 52).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("authorizedTV-" + item.id)
        }
      }
      .sheet(item: $selected) { item in
        TVAuthorizedPlayerSheet(entry: item)
      }
    }
  }
}

private struct TVAuthorizedPlayerSheet: View {
  @Environment(\.dismiss) private var dismiss
  let entry: TVAuthorizedNews
  @State private var error: String?
  @State private var attempt = 0

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          #if DEBUG
          if ProcessInfo.processInfo.arguments.contains("-uiTest") {
            Color.black.frame(height: 240).accessibilityIdentifier("authorizedTVFixture")
          } else {
            player
          }
          #else
          player
          #endif
          if let error {
            Text(error).font(.footnote).foregroundStyle(.secondary)
            Button("重新加载") { self.error = nil; attempt += 1 }
          }
          Text("由 \(entry.author) 提供，保留 YouTube 官方播放器、广告与播放权限。直播可能结束或被发布方禁止嵌入。")
            .font(.footnote).foregroundStyle(.secondary)
          Link("频道：\(entry.author)", destination: entry.channelURL).font(.caption)
        }.padding()
      }
      .navigationTitle(entry.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
  }

  private var player: some View {
    GeometryReader { proxy in
      TVAuthorizedWebPlayer(entry: entry, error: $error)
        .id(attempt)
        .frame(width: proxy.size.width, height: proxy.size.height)
    }
    .aspectRatio(16 / 9, contentMode: .fit)
    .frame(minHeight: 220)
    .accessibilityIdentifier("authorizedTVPlayer")
  }
}

private struct TVAuthorizedWebPlayer: UIViewRepresentable {
  let entry: TVAuthorizedNews
  @Binding var error: String?

  func makeCoordinator() -> Coordinator { Coordinator(error: $error) }

  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.allowsInlineMediaPlayback = true
    config.mediaTypesRequiringUserActionForPlayback = .all
    let view = WKWebView(frame: .zero, configuration: config)
    view.navigationDelegate = context.coordinator
    view.scrollView.isScrollEnabled = false
    var request = URLRequest(url: entry.embedURL)
    // Google's required application identity, not impersonating a browser or
    // bypassing access controls.
    if let bundle = Bundle.main.bundleIdentifier {
      request.setValue(TVAuthorizedNews.referrer(bundleID: bundle), forHTTPHeaderField: "Referer")
    }
    view.load(request)
    return view
  }
  func updateUIView(_ uiView: WKWebView, context: Context) {}
  static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
    uiView.stopLoading()
    uiView.navigationDelegate = nil
    uiView.loadHTMLString("", baseURL: nil)
  }
  final class Coordinator: NSObject, WKNavigationDelegate {
    @Binding var error: String?
    init(error: Binding<String?>) { _error = error }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
      self.error = "官方播放器加载失败（\((error as NSError).code)）。"
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
      self.error = "官方播放器加载失败（\((error as NSError).code)）。"
    }
  }
}
