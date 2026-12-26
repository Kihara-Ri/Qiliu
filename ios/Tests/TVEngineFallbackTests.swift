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
    // A counter that once displayed a picture cannot prove continuous output.
    var frozen = TVCompatibilityEvidence()
    frozen.observe(decoded: 60, displayed: 60, hasOutput: true, advancing: true, interval: 0.4)
    for _ in 0..<31 {
      frozen.observe(decoded: 60, displayed: 60, hasOutput: true, advancing: true, interval: 0.4)
    }
    expect(frozen.missingPicture, "Audio advances but video counter freezes")
    var steady = TVCompatibilityEvidence()
    for i in 1...100 {
      steady.observe(decoded: i*12, displayed: i*12, hasOutput: true, advancing: true, interval: 0.4)
    }
    expect(steady.observedPicture && !steady.missingPicture, "Continuous pictures never false stall")
    expect(TVEngineFallbackPolicy.prefersCompatibility(explicit: nil) == false, "Automatic fallback must not persist across retry")
    expect(TVEngineFallbackPolicy.prefersCompatibility(explicit: true), "Explicit selection still supported")
    expect(!TVEngineFallbackPolicy.canAutomaticallyRetry(explicit: false, result: .videoMissing), "Explicit native selection respected")
    expect(!TVEngineFallbackPolicy.canAutomaticallyRetry(explicit: nil, result: .videoMissing), "Audio only: try another native route rather than VLC")
    expect(!TVEngineFallbackPolicy.canAutomaticallyRetry(explicit: nil, result: .corrupt), "Corrupt source: next native variant rather than costly VLC")
    expect(TVEngineFallbackPolicy.canAutomaticallyRetry(explicit: nil, result: .codec("decode")), "Confirmed codec error permits compatibility")

    var startup = TVNativePictureEvidence()
    for i in 0..<10 { startup.observe(.corrupt, at: Double(i)*0.4) }
    expect(!startup.failed && !startup.validPicture, "Do not abandon a four-second HLS segment before next keyframe")
    for i in 10..<33 { startup.observe(.normal, at: Double(i)*0.4) }
    expect(startup.validPicture && !startup.failed, "Transient corruption followed by sustained genuine picture")
    var persistent = TVNativePictureEvidence()
    for i in 0..<23 { persistent.observe(.corrupt, at: Double(i)*0.4) }
    expect(persistent.failed && !persistent.validPicture, "Corruption beyond two four-second segments is rejected")
    let gray: [UInt8] = Array(repeating: [UInt8](arrayLiteral: 128, 128, 128, 255), count: 256).flatMap { $0 }
    expect(TVFrameTone.classify(rgba: gray) == .neutralGray, "Uniform middle gray detected")
    var varied = gray
    for i in stride(from: 0, to: varied.count, by: 16) { varied[i] = 0; varied[i+1] = 200 }
    expect(TVFrameTone.classify(rgba: varied) == .normal, "Real detail not classified gray")
    var blocks = gray
    for y in 0..<16 {
      for x in 0..<16 {
        let i = (y*16+x)*4
        let v = UInt8([158, 142, 174, 159][x/4])
        blocks[i] = y < 3 ? UInt8((x*21+y*9)%256) : v
        blocks[i+1] = y < 3 ? UInt8((x*15+y*33)%256) : v+9
        blocks[i+2] = v+2
      }
    }
    expect(TVFrameTone.classify(rgba: blocks) == .neutralGray, "Gray vertical blocks with detailed top")
    var monochrome = gray
    for y in 0..<16 { for x in 0..<16 {
      let i = (y*16+x)*4; let v = UInt8(40 + (y*9 + x*7)%170)
      monochrome[i] = v; monochrome[i+1] = v; monochrome[i+2] = v
    }}
    expect(TVFrameTone.classify(rgba: monochrome) == .normal, "Grayscale picture with vertical detail is not gray block")
    var tone = TVGrayFrameEvidence()
    tone.observe(.neutralGray, at: 0)
    tone.observe(.neutralGray, at: 1.9)
    expect(!tone.persistentGray, "Single scene not premature")
    tone.observe(.neutralGray, at: 3.8)
    expect(tone.persistentGray, "Sustained gray triggers retry")
    tone.observe(.normal, at: 5)
    expect(!tone.persistentGray && tone.normalObserved && !tone.stableNormal, "One valid frame clears without confirming playback")
    tone.observe(.normal, at: 7)
    expect(tone.stableNormal, "Two valid samples are required")
    print("\(checks) decoder fallback contracts passed")
  }
}
