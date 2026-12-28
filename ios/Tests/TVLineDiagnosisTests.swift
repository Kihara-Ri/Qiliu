import Foundation

@main
struct TVLineDiagnosisTests {
  static func main() throws {
    var tests = 0
    func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label)
      tests += 1
    }
    let logos = """
    [
      {"channel":"A.jp","feed":"affiliate","in_use":true,"format":"PNG","url":"https://example.org/affiliate.png"},
      {"channel":"A.jp","feed":null,"in_use":false,"format":"PNG","url":"https://example.org/obsolete.png"},
      {"channel":"A.jp","feed":null,"in_use":true,"format":"PNG","url":"https://example.org/channel.png"},
      {"channel":"A.jp","feed":null,"in_use":true,"format":"PNG","url":"https://example.org/duplicate.png"},
      {"channel":"B.jp","feed":null,"in_use":true,"format":"SVG","url":"https://example.org/unsupported.svg"},
      {"channel":"C.jp","feed":null,"in_use":true,"format":"PNG","url":"http://example.org/insecure.png"},
      {"channel":"D.jp","feed":null,"in_use":true,"format":"WEBP","url":"https://example.org/d.webp"},
      {"channel":"E.jp","feed":null,"in_use":true,"format":"PNG","url":"https://127.0.0.1/private.png"},
      {"channel":"F.jp","feed":null,"in_use":true,"format":"PNG","url":"https://private.local/test.png"},
      {"channel":"G.jp","feed":null,"in_use":true,"format":"PNG","url":"https://user:pass@example.org/test.png"},
      {"channel":"H.jp","feed":"affiliate","in_use":true,"format":"JPEG","url":"https://example.org/allowed-fallback.jpg"}
    ]
    """
    let rows = try JSONDecoder().decode([ChannelLogoRecord].self, from: Data(logos.utf8))
    let selected = ChannelLogoSelection.select(rows)
    expect(selected.count == 3, "Reject unsafe, unsupported and inactive entries")
    expect(selected["A.jp"]?.lastPathComponent == "channel.png", "Prefer active channel-wide logo")
    expect(selected["D.jp"]?.lastPathComponent == "d.webp", "Support raster WebP")
    expect(selected["H.jp"]?.lastPathComponent == "allowed-fallback.jpg", "Fallback to feed if sole current raster")
    expect(ChannelLogoSelection.catalogID("iptv:A.jp") == "A.jp", "IPTV channel identity")
    expect(ChannelLogoSelection.catalogID("https://tv.cctv.com/live/cctv13/") == "CCTV13.cn", "Old CCTV source identity")
    expect(ChannelLogoSelection.builtin.count == 2, "Known CCTV marks")

    let generic = PlaybackDiagnosis.inspectManifest("Forbidden", status: 403)
    expect(generic == .http(403), "403 alone is not confirmed geo")
    expect(!generic.isPositive, "403 isn't reachable")
    expect(PlaybackDiagnosis.inspectManifest("This content is not available in your region", status: 403) == .geographicRestriction, "Explicit geographic evidence")
    expect(PlaybackDiagnosis.inspectManifest("legal", status: 451) == .http(451), "Legal restriction not necessarily geo")
    expect(PlaybackDiagnosis.inspectManifest("not found", status: 404) == .http(404), "HTTP 404")
    expect(PlaybackDiagnosis.inspectManifest("<html>Oops</html>").title == "播放清单异常", "HTML 200 is not a playlist")
    expect(PlaybackDiagnosis.inspectManifest("#EXTM3U\n#EXT-X-VERSION:3").title == "播放清单异常", "Empty HLS not usable")
    let master = PlaybackDiagnosis.inspectManifest("""
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=400000,CODECS="avc1.64001f,mp4a.40.2"
    variant.m3u8
    """)
    expect(master.title == "HLS 清单可读", "Master manifest syntax")
    expect(master.detail.contains("avc1.64001f") && master.detail.contains("未解码"), "Report declared codec, not compatibility")
    expect(master.detail.contains("尚不能判断"), "Manifest 200 cannot prove playback")
    let aes = PlaybackDiagnosis.inspectManifest("""
    #EXTM3U
    #EXT-X-KEY:METHOD=AES-128,URI="https://example.invalid/key"
    #EXTINF:6.0,
    fake.ts
    """)
    expect(aes.detail.contains("不能据此认定 DRM"), "Ordinary AES-128 encryption distinct from DRM")
    expect(!aes.detail.contains("example.invalid"), "No private token or URL leakage")
    let drm = PlaybackDiagnosis.inspectManifest("""
    #EXTM3U
    #EXT-X-KEY:METHOD=SAMPLE-AES,KEYFORMAT="com.apple.streamingkeydelivery",URI="skd://foo"
    #EXTINF:6.0,
    mock.m4s
    """)
    expect(drm.detail.contains("保护机制信号"), "DRM signaling is explicit without claiming authorization error")
    expect(drm.title == "HLS 清单可读", "DRM signaling is not playback success")
    let part = PlaybackDiagnosis.inspectManifest("#EXTM3U\n#EXT-X-PART:DURATION=0.33,URI=\"part.m4s\"")
    expect(part.title == "HLS 清单可读", "LL-HLS parts recognized")
    expect(PlaybackDiagnosis.classify(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)).title == "网络连接失败", "Timeout networking error")
    expect(PlaybackDiagnosis.classify(error: NSError(domain: "AVFoundationErrorDomain", code: -11833)).title == "格式或解码失败", "AV decoder error")
    expect(PlaybackDiagnosis.classify(error: NSError(domain: "AVFoundationErrorDomain", code: -11831)).title == "授权或受保护内容", "AV protected content error")
    expect(PlaybackDiagnosis.classify(error: NSError(domain: "AVFoundationErrorDomain", code: -11829)).title == "播放清单异常", "AV parse error")
    let underlying = NSError(domain: "AVFoundationErrorDomain", code: -11800, userInfo: [
      NSUnderlyingErrorKey: NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost)])
    expect(PlaybackDiagnosis.classify(error: underlying).detail.contains("域名解析失败"), "Underlying DNS evidence")
    expect(PlaybackDiagnosis.classify(error: nil, fallback: .timeout) == .timeout, "No error is not geo/codec")
    expect(PlaybackDiagnosis.classify(error: NSError(domain: "Secret@example.invalid", code: 99)).detail.contains("系统错误域"), "Safe unknown domain")
    expect(PlaybackDiagnosis.classify(error: nil, httpStatus: 503) == .http(503), "AV server status evidence")
    expect(PlaybackDiagnosis.videoDecoded.detail.contains("不保证之后"), "Actual frame does not imply indefinite stability")
    print("\(tests) TV logo and diagnosis contracts passed")
  }
}
