/// 有声音不代表有画面。只累计播放时钟确实在走的时间，卡顿和手动暂停不算。
struct VideoStartupEvidence {
  private(set) var observedFrame = false
  private(set) var advancingWithoutFrame = 0.0
  mutating func observe(frame: Bool, advancing: Bool, interval: Double) {
    if frame { observedFrame = true }
    if advancing && !observedFrame { advancingWithoutFrame += max(0, min(interval, 1)) }
  }
  var missingVideo: Bool { !observedFrame && advancingWithoutFrame >= 12 }
  var ready: Bool { observedFrame }
}
