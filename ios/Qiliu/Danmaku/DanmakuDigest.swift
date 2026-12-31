import Foundation

/// 把连续的弹幕整理成一份能读的短记录：去掉噪声，合并重复内容，只留最近几分钟。
/// 与平台无关，只在内存里保存；规则与桌面 src-tauri/src/danmaku.rs 一致。时间一律用单调时钟的秒数。
struct ChatMessage: Equatable {
  var text: String
  /// 平台标明的表情贴图、抽奖口令等，不是观众打的字。
  var automatic = false
  /// 正文里的表情代码（如“[dog]”）对应的图片地址。
  var emotes: [String: String] = [:]
}

struct DanmakuLine: Identifiable, Equatable {
  let id: Int
  let text: String
  var count: Int
  let firstSeen: TimeInterval
  fileprivate let key: String

  /// 重复多的和说得具体的优先。
  fileprivate var weight: Double {
    let length = Double(min(key.unicodeScalars.count, 20))
    let question = (text.contains("?") || text.contains("？")) && length >= 4
    return log(Double(count)) * 2 + length / 10 + (question ? 0.5 : 0)
  }

  /// 两条只是同一句短口号的变体，例如“牛逼”和“太牛逼了”。
  fileprivate func echoes(_ other: DanmakuLine) -> Bool {
    let (short, long) = key.utf8.count < other.key.utf8.count ? (self, other) : (other, self)
    return short.key.unicodeScalars.count >= 2 && long.key.unicodeScalars.count <= 8
      && long.key.contains(short.key)
  }
}

struct DanmakuDigest {
  static let window: TimeInterval = 180
  /// 同一内容在这段时间内合并成一条，之后再出现就另起一条，保证时间分组准确。
  static let mergeSpan: TimeInterval = 60
  /// 每一小段结束时定下留哪几条，之后不再变，读的时候列表就不会来回跳。
  static let slice: TimeInterval = 20
  static let linesPerSlice = 4
  private static let maxCandidates = 500
  private static let maxEmotes = 500

  private var settled = [DanmakuLine]()
  private var current = [DanmakuLine]()
  private var sliceStart: TimeInterval?
  private var nextID = 0
  /// 正在进行的抽奖口令。
  private var muted: String?
  private(set) var emotes = [String: String]()

  /// 抽奖口令往往在刷屏之后才查得到，所以连已经记下的一起去掉。`nil` 表示抽奖结束。
  mutating func mute(_ password: String?) {
    let key = password.map(Self.mergeKey) ?? ""
    muted = key.isEmpty ? nil : key
    if let muted {
      settled.removeAll { $0.key == muted }
      current.removeAll { $0.key == muted }
    }
  }

  /// 返回 `false` 表示这条被当作噪声丢弃。
  @discardableResult
  mutating func push(_ message: ChatMessage, now: TimeInterval) -> Bool {
    settle(now)
    let key = Self.mergeKey(message.text)
    if key.isEmpty || message.automatic || muted == key { return false }
    for (code, url) in message.emotes where emotes.count < Self.maxEmotes { emotes[code] = url }
    var index = settled.count - 1
    while index >= 0 && now - settled[index].firstSeen < Self.mergeSpan {
      if settled[index].key == key {
        settled[index].count += 1
        return true
      }
      index -= 1
    }
    if let index = current.firstIndex(where: { $0.key == key }) {
      current[index].count += 1
      return true
    }
    if sliceStart == nil { sliceStart = now }
    if current.count < Self.maxCandidates {
      current.append(DanmakuLine(
        id: nextID, text: message.text.trimmingCharacters(in: .whitespacesAndNewlines), count: 1,
        firstSeen: now, key: key))
      nextID += 1
    }
    return true
  }

  mutating func lines(now: TimeInterval) -> [DanmakuLine] {
    settle(now)
    return settled + pick().map { current[$0] }
  }

  /// 当前这一小段里值得留下的几条，返回按时间排列的下标。人少时全部留下。
  private func pick() -> [Int] {
    if current.count <= Self.linesPerSlice { return Array(current.indices) }
    // 权重相同时先说的优先。
    let order = current.indices.sorted {
      let (a, b) = (current[$0].weight, current[$1].weight)
      return a == b ? $0 < $1 : a > b
    }
    var picked = [Int]()
    for index in order {
      let line = current[index]
      let repeated = picked.contains { current[$0].echoes(line) }
        || settled.reversed().prefix { line.firstSeen - $0.firstSeen < Self.mergeSpan }
          .contains { $0.echoes(line) }
      if !repeated { picked.append(index) }
      if picked.count == Self.linesPerSlice { break }
    }
    return picked.sorted()
  }

  private mutating func settle(_ now: TimeInterval) {
    if let start = sliceStart, now - start >= Self.slice {
      settled += pick().map { current[$0] }
      current = []
      sliceStart = nil
    }
    let expired = settled.prefix { now - $0.firstSeen >= Self.window }.count
    settled.removeFirst(expired)
  }

  /// 用来判断两条弹幕是不是同一句话。空字符串表示没有可读内容。
  static func mergeKey(_ text: String) -> String {
    var kept = [Unicode.Scalar]()
    var question = false
    var rest = Substring(text).unicodeScalars
    while let first = rest.first {
      // “[赞]”“[某某表情包_开心]”这类表情代码；其他较长的方括号内容当作正文。
      if first == "[", let end = rest.firstIndex(of: "]") {
        let name = rest[rest.index(after: rest.startIndex)..<end]
        if name.contains("_") || name.count <= 12 {
          rest = rest[rest.index(after: end)...]
          continue
        }
      }
      rest.removeFirst()
      var scalar = first
      if (0xff01...0xff5e).contains(scalar.value), let narrow = Unicode.Scalar(scalar.value - 0xfee0) {
        scalar = narrow
      }
      if scalar == "?" { question = true }
      if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
        kept.append(contentsOf: scalar.properties.lowercaseMapping.unicodeScalars)
      }
    }
    // 一串问号也是观众的反应，保留；其他纯标点和 emoji 丢弃。
    if kept.isEmpty { return question ? "?" : "" }
    var unit = kept.count
    for size in stride(from: 1, through: kept.count / 2, by: 1) where kept.count % size == 0 {
      if zip(kept, kept.dropFirst(size)).allSatisfy(==) {
        unit = size
        break
      }
    }
    var result = String.UnicodeScalarView()
    result.append(contentsOf: kept.prefix(unit))
    return String(result)
  }
}
