import AVFoundation

/// Detect a persistent, mostly undecodable picture (gray body under a noisy top strip),
/// as produced by scrambled or damaged TV streams. Ten samples in a row span an HLS segment.
/// Only check the first seconds. A fully gray fade or a black letterbox isn't a failure.
struct VideoHealth {
  let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
  ])
  private var suspicious = 0
  private var checked = 0
  var finished: Bool { checked >= 24 }

  mutating func looksCorrupted(_ time: CMTime) -> Bool {
    guard checked < 24, output.hasNewPixelBuffer(forItemTime: time),
      let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil),
      CVPixelBufferGetPlaneCount(buffer) == 2,
      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
    else { return false }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return false }
    let w = CVPixelBufferGetWidthOfPlane(buffer, 0)
    let h = CVPixelBufferGetHeightOfPlane(buffer, 0)
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    var bottom = 0
    var top = 0
    for y in [1, 2, 3, 12, 14, 16, 18] {
      let row = base.advanced(by: stride * (h * y / 20)).assumingMemoryBound(to: UInt8.self)
      for x in 1...32 {
        let v = Int(row[w * x / 33])
        if y >= 12 && abs(v - 128) <= 2 { bottom += 1 }
        if y <= 3 && abs(v - 128) > 15 { top += 1 }
      }
    }
    checked += 1
    suspicious = bottom >= 122 && top >= 6 ? suspicious + 1 : 0
    return suspicious >= 10
  }
}
