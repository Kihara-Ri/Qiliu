import SwiftUI
import UIKit
import ImageIO
#if canImport(MobileVLCKit)
import MobileVLCKit
#endif

struct NativeVLCReport {
  let seconds: Double
  let decoded: Int
  let displayed: Int
  let hasOutput: Bool
  let size: CGSize
  let failed: Bool
  let ended: Bool
}

/// A small independent adapter using VideoLAN's documented player, data and
/// video-output APIs. Never extracts media from official-site internals.
@MainActor
final class NativeVLCDriver {
  static var available: Bool {
    #if canImport(MobileVLCKit)
    true
    #else
    false
    #endif
  }
  let surface = UIView(frame: .zero)
  private(set) var activeID: UUID?
  #if canImport(MobileVLCKit)
  // Allow VideoLAN to pick the supported hardware decoder; do not force every stream through the CPU.
  private lazy var player = VLCMediaPlayer(options: ["--avcodec-hw=any"])
  private var pendingSnapshot: URL?
  private var snapshotRequestedAt = Date.distantPast
  private var lastSnapshotRequest = Date.distantPast
  #endif

  init() { surface.backgroundColor = .black; surface.clipsToBounds = true }

  func start(_ url: URL, volume: Float, muted: Bool) -> UUID? {
    #if canImport(MobileVLCKit)
    stop()
    let id = UUID()
    activeID = id
    player.drawable = surface
    player.media = VLCMedia(url: url)
    let audio: VLCAudio? = player.audio
    audio?.volume = Int32(max(0, min(100, Int(volume * 100))))
    audio?.isMuted = muted
    player.play()
    return id
    #else
    return nil
    #endif
  }

  /// Tiny temporary frame from the user's current, already-playing session.
  /// Only its color classification survives; never log or transfer the image.
  func frameTone(_ id: UUID, advancing: Bool) -> TVFrameTone? {
    #if canImport(MobileVLCKit)
    guard activeID == id else { return nil }
    let now = Date()
    if let url = pendingSnapshot {
      if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
        pendingSnapshot = nil
        try? FileManager.default.removeItem(at: url)
        var pixels = [UInt8](repeating: 0, count: 16*16*4)
        let result = pixels.withUnsafeMutableBytes { bytes -> Bool in
          guard let ctx = CGContext(data: bytes.baseAddress, width: 16, height: 16,
            bitsPerComponent: 8, bytesPerRow: 16*4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
          ctx.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
          return true
        }
        return result ? TVFrameTone.classify(rgba: pixels) : nil
      }
      if now.timeIntervalSince(snapshotRequestedAt) < 2 { return nil }
      try? FileManager.default.removeItem(at: url)
      pendingSnapshot = nil
    }
    guard advancing, player.hasVideoOut, player.videoSize.width > 0,
      player.videoSize.height > 0, now.timeIntervalSince(lastSnapshotRequest) >= 1.8
    else { return nil }
    let url = FileManager.default.temporaryDirectory.appending(path: "qiliu-frame-\(UUID().uuidString).png")
    pendingSnapshot = url
    snapshotRequestedAt = now
    lastSnapshotRequest = now
    if !QiliuTryVideoSnapshot(player, url.path, 64, 0) {
      pendingSnapshot = nil
      try? FileManager.default.removeItem(at: url)
    }
    #endif
    return nil
  }

  func report(_ id: UUID) -> NativeVLCReport? {
    #if canImport(MobileVLCKit)
    guard activeID == id, let media = player.media else { return nil }
    let stats = media.statistics
    return NativeVLCReport(seconds: Double(player.time.intValue) / 1000,
      decoded: Int(stats.decodedVideo), displayed: Int(stats.displayedPictures),
      hasOutput: player.hasVideoOut, size: player.videoSize,
      failed: player.state == .error, ended: player.state == .ended)
    #else
    return nil
    #endif
  }

  func setPaused(_ paused: Bool) {
    #if canImport(MobileVLCKit)
    guard activeID != nil else { return }
    if paused { player.pause() } else { player.play() }
    #endif
  }

  func setVolume(_ volume: Float, muted: Bool) {
    #if canImport(MobileVLCKit)
    guard activeID != nil else { return }
    let audio: VLCAudio? = player.audio
    audio?.volume = Int32(max(0, min(100, Int(volume * 100))))
    audio?.isMuted = muted
    #endif
  }

  func stop(_ token: UUID? = nil) {
    #if canImport(MobileVLCKit)
    if let token, token != activeID { return }
    guard activeID != nil else { return }
    activeID = nil
    if let url = pendingSnapshot { try? FileManager.default.removeItem(at: url) }
    pendingSnapshot = nil
    lastSnapshotRequest = .distantPast
    player.stop()
    player.media = nil
    player.drawable = nil
    #endif
  }
}

/// Keep original SwiftUI controls and substitute only the rendering surface.
struct CompatibilityVideo: UIViewRepresentable {
  let driver: NativeVLCDriver
  func makeUIView(context: Context) -> UIView { driver.surface }
  func updateUIView(_ view: UIView, context: Context) {}
}
