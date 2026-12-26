import Foundation
@main struct TVEngineFallbackTests {
  static func main() {
    var checks = 0
    func expect(_ value: @autoclosure () -> Bool, _ reason: String) {
      precondition(value(), reason); checks += 1
    }
    expect(TVEngineFallbackPolicy.canRetry(.videoMissing), "Audio-only fails native video")
    expect(TVEngineFallbackPolicy.canRetry(.codec("decoder error")), "Codec failures may use alternate decoder")
    expect(TVEngineFallbackPolicy.canRetry(.displayMissing), "Render failure can use alternate decoder")
    expect(!TVEngineFallbackPolicy.canRetry(.http(403)), "Do not retry for authorization denial")
    expect(!TVEngineFallbackPolicy.canRetry(.protected("DRM")), "No protected-content fallback")
    expect(!TVEngineFallbackPolicy.canRetry(.geographicRestriction), "No region bypass")
    expect(!TVEngineFallbackPolicy.canRetry(.network("offline")), "Network failure is not decoder failure")
    expect(TVEngineFallbackPolicy.manifestAllowsCompatibility(.manifestReachable("HTTP 200；媒体清单")), "Plain readable manifest")
    expect(!TVEngineFallbackPolicy.manifestAllowsCompatibility(.manifestReachable("HTTP 200；声明 AES-128 加密")), "No key-bearing playlist")
    expect(!TVEngineFallbackPolicy.manifestAllowsCompatibility(.manifestReachable("仅检查前部文本")), "No truncated manifest")
    expect(!TVEngineFallbackPolicy.manifestAllowsCompatibility(.http(403)), "No access denial workaround")
    let encrypted = PlaybackDiagnosis.inspectManifest("#EXTM3U\n#EXT-X-KEY:METHOD=TEST,URI=\"key\"\n#EXTINF:4,\nsegment.ts")
    expect(!TVEngineFallbackPolicy.manifestAllowsCompatibility(encrypted), "Unknown key declaration rejected")
    var video = TVCompatibilityEvidence()
    for _ in 0..<31 { video.observe(decoded: 0, displayed: 0, hasOutput: false, advancing: true, interval: 0.4) }
    expect(video.missingPicture && !video.observedPicture, "Reject audio-only")
    var paused = TVCompatibilityEvidence()
    for _ in 0..<40 { paused.observe(decoded: 0, displayed: 0, hasOutput: false, advancing: false, interval: 0.4) }
    expect(!paused.missingPicture, "Do not count stalled clock")
    var decodedOnly = TVCompatibilityEvidence()
    decodedOnly.observe(decoded: 8, displayed: 0, hasOutput: true, advancing: true, interval: 0.4)
    expect(!decodedOnly.observedPicture, "Decoded blocks without display are insufficient")
    decodedOnly.observe(decoded: 12, displayed: 3, hasOutput: true, advancing: true, interval: 0.4)
    expect(decodedOnly.observedPicture, "VLC reported displayed picture")
    let gray: [UInt8] = Array(repeating: [UInt8](arrayLiteral: 128, 128, 128, 255), count: 256).flatMap { $0 }
    expect(TVFrameTone.classify(rgba: gray) == .neutralGray, "Uniform middle gray detected")
    var varied = gray
    for i in stride(from: 0, to: varied.count, by: 16) { varied[i] = 0; varied[i+1] = 200 }
    expect(TVFrameTone.classify(rgba: varied) == .normal, "Real detail not classified gray")
    var tone = TVGrayFrameEvidence()
    tone.observe(.neutralGray, at: 0)
    tone.observe(.neutralGray, at: 1.9)
    expect(!tone.persistentGray, "Single scene not premature")
    tone.observe(.neutralGray, at: 3.8)
    expect(tone.persistentGray, "Sustained gray triggers retry")
    tone.observe(.normal, at: 5)
    expect(!tone.persistentGray && tone.normalObserved, "Valid frame clears gray evidence")
    print("\(checks) decoder fallback contracts passed")
  }
}
