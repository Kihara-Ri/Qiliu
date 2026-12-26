import Foundation

enum PlaybackDiagnosis: Equatable {
  case connecting
  case videoDecoded
  case clockAdvanced
  case videoMissing
  case displayMissing
  case blackVideo
  case grayVideo
  case http(Int)
  case geographicRestriction
  case network(String)
  case manifest(String)
  case manifestReachable(String)
  case codec(String)
  case protected(String)
  case timeout
  case stalled
  case ended
  case corrupt
  case unavailable(String)
  case unknown(String)
  case notHLS

  var title: String {
    switch self {
    case .connecting: return "正在连接"
    case .videoDecoded: return "已解码视频帧"
    case .clockAdvanced: return "播放时钟推进"
    case .videoMissing: return "未观察到视频画面"
    case .displayMissing: return "已解码但图层未准备好"
    case .blackVideo: return "检测到持续近黑画面"
    case .grayVideo: return "检测到持续灰屏"
    case .http(let status): return "HTTP \(status)"
    case .geographicRestriction: return "明确的地区限制"
    case .network: return "网络连接失败"
    case .manifest: return "播放清单异常"
    case .manifestReachable: return "HLS 清单可读"
    case .codec: return "格式或解码失败"
    case .protected: return "授权或受保护内容"
    case .timeout: return "启动超时"
    case .stalled: return "播放停滞"
    case .ended: return "直播流结束"
    case .corrupt: return "检测到持续异常画面"
    case .unavailable: return "未取得播放线路"
    case .unknown: return "未能确定失败原因"
    case .notHLS: return "不是明确的 HLS 清单地址"
    }
  }

  var detail: String {
    switch self {
    case .connecting: return "尚未取得播放结果。"
    case .videoDecoded: return "实际观察到播放器输出视频帧；只证明当时已解码，不保证之后持续播放。"
    case .clockAdvanced: return "系统播放时钟已有推进，但尚未观察到视频帧，不能确认画面正常。"
    case .videoMissing: return "播放时钟持续推进约 12 秒，但播放器仍未输出视频帧。可能是仅音频、源站或解码异常；不能据此确定地区限制。"
    case .displayMissing: return "解码器已输出帧，但可见的 AVPlayerLayer 没有报告可显示画面；已尝试重新初始化显示层。"
    case .blackVideo: return "抽样帧持续接近黑色；可能来自源站、内容本身或解码异常，不能据此认定地区原因。"
    case .grayVideo: return "已解码并输出视频，但多个相隔数秒的采样画面呈大面积均匀灰色或纵向块状异常，疑似花屏；不能据此认定地区限制。"
    case .http(let status):
      switch status {
      case 401: return "服务器要求身份验证。"
      case 403: return "服务器拒绝访问；仅凭 403 无法判断是地区、权限、令牌失效或其他原因。"
      case 404, 410: return "服务器返回资源不存在或已移除。"
      case 429: return "服务器限制请求频率，请稍后再试。"
      case 451: return "服务器报告法律限制，未说明具体地区或原因。"
      case 500...599: return "服务器返回服务端错误。"
      default: return "服务器返回 HTTP 错误码，具体原因未确认。"
      }
    case .geographicRestriction: return "服务器响应明确表示当前地区不可用，请使用官方授权观看方式。"
    case .network(let evidence), .manifest(let evidence), .manifestReachable(let evidence),
      .codec(let evidence), .protected(let evidence), .unavailable(let evidence),
      .unknown(let evidence): return evidence
    case .timeout: return "等待期间没有观察到可播放进展；不能据此认定地区限制或网络故障。"
    case .stalled: return "实际播放曾推进，之后长时间没有进展；原因未确认。"
    case .ended: return "播放器收到直播结束事件，原因未确认。"
    case .corrupt: return "视频帧抽样发现持续异常；无法仅凭画面确定源站、编码或网络是哪一方的问题。"
    case .notHLS: return "为避免下载媒体，仅检查明确的 .m3u8 文本清单。"
    }
  }

  var isPositive: Bool {
    switch self { case .videoDecoded, .clockAdvanced, .manifestReachable: return true; default: return false }
  }

  /// Classify only explicit evidence, and expose domain/code instead of raw
  /// error strings containing signed URLs, credentials or private parameters.
  static func classify(error: Error?, httpStatus: Int? = nil, fallback: Self = .unknown("播放器没有提供进一步的错误信息。")) -> Self {
    if let status = httpStatus, (400...599).contains(status) { return .http(status) }
    var current = error.map { $0 as NSError }
    var unknown: Self?
    for _ in 0..<5 {
      guard let err = current else { break }
      let domain = err.domain
      let code = err.code
      let safeDomain = ["AVFoundationErrorDomain", NSURLErrorDomain, "CoreMediaErrorDomain", NSOSStatusErrorDomain].contains(domain) ? domain : "系统错误域"
      let evidence = "\(safeDomain) \(code)"
      if domain == "AVFoundationErrorDomain" {
        switch code {
        case -11831, -11835, -11836:
          return .protected("AVFoundation 报告内容受保护或未授权（\(evidence)）。")
        case -11821, -11833, -11839, -11848, -11855, -11864:
          return .codec("AVFoundation 报告解码器、格式或媒体数据不兼容（\(evidence)）。")
        case -11828, -11829, -11853:
          return .manifest("AVFoundation 无法识别或解析媒体格式（\(evidence)）；未确认是哪层文件。")
        default: break
        }
      } else if domain == NSURLErrorDomain {
        let description: String
        switch code {
        case NSURLErrorTimedOut: description = "网络请求超时"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: description = "域名解析失败"
        case NSURLErrorCannotConnectToHost: description = "无法连接服务器"
        case NSURLErrorNetworkConnectionLost: description = "网络连接中断"
        case NSURLErrorNotConnectedToInternet: description = "系统报告未连接互联网"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
          NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot:
          description = "TLS 安全连接或服务器证书验证失败"
        case NSURLErrorBadServerResponse: description = "服务器响应异常"
        default: description = "系统报告 URL 请求失败"
        }
        return .network("\(description)（\(evidence)）。")
      } else if domain == "CoreMediaErrorDomain" && (400...599).contains(code) {
        return .http(code)
      }
      unknown = .unknown("系统错误：\(evidence)。未确认更具体原因。")
      current = err.userInfo[NSUnderlyingErrorKey] as? NSError
    }
    return unknown ?? fallback
  }

  /// Only response text explicitly reporting geography qualifies, never a
  /// guess based on status code, server location, or generic permission errors.
  static func saysGeographicallyBlocked(_ text: String) -> Bool {
    let lower = text.lowercased()
    return ["not available in your country", "not available in your region",
      "not available in your location", "geo-blocked", "geoblocked",
      "not available outside", "your country is not supported",
      "お住まいの地域ではご利用", "国外からはご利用", "所在地区无法观看", "您所在的地区不可用"]
      .contains { lower.contains($0) }
  }

  static func inspectManifest(_ text: String, status: Int = 200, truncated: Bool = false) -> Self {
    // A geo message is meaningful only on a rejected/non-HLS response.
    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
    let lines = clean.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    if !(200...299).contains(status) {
      return saysGeographicallyBlocked(clean) ? .geographicRestriction : .http(status)
    }
    guard lines.first == "#EXTM3U" else {
      return saysGeographicallyBlocked(clean) ? .geographicRestriction
        : .manifest("HTTP \(status) 返回的不是 HLS #EXTM3U 清单。")
    }
    let variants = lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF:") }.count
    let segments = lines.filter { $0.hasPrefix("#EXTINF:") }.count
    let refs = lines.filter { !$0.isEmpty && !$0.hasPrefix("#") }.count
    let parts = lines.contains { $0.hasPrefix("#EXT-X-PART:") && $0.contains("URI=") }
    guard (refs > 0 && (variants > 0 || segments > 0)) || parts else {
      return .manifest("HTTP \(status) 返回了 HLS 标记，但未取得可识别的线路或媒体条目。")
    }
    var evidence = ["HTTP \(status)", variants > 0 ? "主清单，声明 \(variants) 档线路" : "媒体清单"]
    // Report only codec identifiers declared in the manifest, not assumed support.
    let codecs = lines.compactMap { row -> [String]? in
      guard row.hasPrefix("#EXT-X-STREAM-INF:"), let start = row.range(of: "CODECS=\""),
        let end = row[start.upperBound...].firstIndex(of: "\"") else { return nil }
      return row[start.upperBound..<end].split(separator: ",").compactMap {
        let value = String($0).trimmingCharacters(in: .whitespaces)
        guard value.count <= 40, value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }) else { return nil }
        return value
      }
    }.flatMap { $0 }
    let distinct = Array(Set(codecs)).sorted().prefix(6)
    if !distinct.isEmpty { evidence.append("声明编码 " + distinct.joined(separator: "、") + "（未解码）") }
    let keys = lines.filter { $0.hasPrefix("#EXT-X-KEY:") || $0.hasPrefix("#EXT-X-SESSION-KEY:") }
    if keys.contains(where: { $0.contains("METHOD=SAMPLE-AES") || ($0.contains("KEYFORMAT=") && !$0.contains("KEYFORMAT=\"identity\"")) }) {
      evidence.append("存在保护机制信号；未尝试授权或 DRM 许可证")
    } else if keys.contains(where: { $0.contains("METHOD=AES-128") }) {
      evidence.append("声明 AES-128 加密；未请求密钥，不能据此认定 DRM")
    } else if keys.contains(where: { !$0.contains("METHOD=NONE") }) {
      evidence.append("存在未确认的加密声明；未获取密钥或许可证")
    }
    if truncated { evidence.append("仅检查前部文本") }
    evidence.append("未读取媒体分片、密钥或许可证，尚不能判断实际播放或编解码器兼容性")
    return .manifestReachable(evidence.joined(separator: "；") + "。")
  }
}

struct LineDiagnosis: Identifiable, Equatable {
  var id = UUID()
  let line: Int
  let host: String
  var result: PlaybackDiagnosis
  var observedFrame = false
  var displayReady = false
  var dimensions: String? = nil
  var qualityLabel: String? = nil
  var engineLabel: String? = nil
}
