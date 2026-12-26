import SwiftUI
import WebKit

/// Opens the broadcaster's actual mobile player in the app, with no extraction,
/// CSS changes, player replacement, user-agent impersonation or rights workaround.
struct TVCCTVOfficialPlayer: View {
  @EnvironmentObject private var model: Playback
  @Environment(\.dismiss) private var dismiss
  let channel: TVCCTVOfficialChannel
  @State private var error: String?
  @State private var revision = 0

  var body: some View {
    NavigationStack {
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          Image(systemName: "checkmark.shield")
          Text("央视官方播放器 · 应用内观看").lineLimit(1)
          Spacer(minLength: 4)
          Button { error = nil; revision += 1 } label: {
            Image(systemName: "arrow.clockwise").frame(width: 36, height: 36)
          }.accessibilityLabel("刷新官方播放器")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12).frame(minHeight: 40)
        Divider()
        if let error {
          VStack(spacing: 10) {
            Text(error).font(.footnote)
            Button("重试") { self.error = nil; revision += 1 }
              .buttonStyle(.bordered)
          }.padding(12)
        }
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTest") {
          VStack(spacing: 12) {
            Image(systemName: "play.rectangle").font(.largeTitle)
            Text("央视官方播放器测试")
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityIdentifier("cctvOfficialFixture")
        } else { embedded }
        #else
        embedded
        #endif
      }
      .navigationTitle(channel.title)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("返回") { dismiss() }.accessibilityIdentifier("closeCCTVOfficial")
        }
        if let current = model.current, TVCCTVOfficialChannel.forSource(current) == channel {
          ToolbarItem(placement: .confirmationAction) {
            Button("原生重试") { dismiss(); model.play(current) }
              .accessibilityIdentifier("retryNativeCCTV")
          }
        }
      }
    }
  }

  private var embedded: some View {
    CCTVOfficialWebView(url: channel.url, error: $error)
      .id(revision)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .accessibilityIdentifier("cctvOfficialWebPlayer")
  }
}

private struct CCTVOfficialWebView: UIViewRepresentable {
  let url: URL
  @Binding var error: String?
  func makeCoordinator() -> Coordinator { Coordinator(error: $error) }
  func makeUIView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.allowsInlineMediaPlayback = true
    config.websiteDataStore = .nonPersistent()
    config.mediaTypesRequiringUserActionForPlayback = .all
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = context.coordinator
    web.load(URLRequest(url: url))
    return web
  }
  func updateUIView(_ view: WKWebView, context: Context) {}
  static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
    view.stopLoading()
    view.navigationDelegate = nil
    view.loadHTMLString("", baseURL: nil)
  }
  final class Coordinator: NSObject, WKNavigationDelegate {
    @Binding var error: String?
    init(error: Binding<String?>) { _error = error }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
      guard navigationAction.targetFrame != nil else { decisionHandler(.cancel); return }
      // Preserve embedded provider frames while restricting full-page navigation
      // to broadcaster-owned HTTPS domains. Do not open Safari or native apps.
      if navigationAction.targetFrame?.isMainFrame == true {
        guard let url = navigationAction.request.url, TVCCTVOfficialChannel.allowsNavigation(url) else {
          error = "官方页面请求跳转其他站点或应用，已停止。"
          decisionHandler(.cancel)
          return
        }
      }
      decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
      if (error as NSError).code != NSURLErrorCancelled {
        self.error = "官方播放器加载失败（\((error as NSError).code)）。"
      }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
      if (error as NSError).code != NSURLErrorCancelled {
        self.error = "官方播放器加载失败（\((error as NSError).code)）。"
      }
    }
  }
}

/// The international channel doesn't have a verified compatible native source.
/// This row opens actual in-app official viewing; never claims a working HLS URL.
struct CCTVInternationalRow: View {
  @EnvironmentObject private var model: Playback
  @Environment(\.qiliuPalette) private var palette
  var body: some View {
    Button { model.openOfficialTV(.cctv4) } label: {
      HStack(spacing: 10) {
        Image(systemName: "tv.fill").foregroundStyle(palette.accent).frame(width: 36, height: 36)
        VStack(alignment: .leading, spacing: 3) {
          Text(TVCCTVOfficialChannel.cctv4.title).font(.subheadline).foregroundStyle(palette.ink)
          Text("应用内官方播放器 · 中文国际频道").font(.caption).foregroundStyle(palette.muted)
        }
        Spacer()
        Image(systemName: "play.fill").font(.caption).foregroundStyle(palette.muted)
      }
      .padding(.horizontal, 8).frame(minHeight: 52).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("cctvInternationalPlayer")
  }
}
