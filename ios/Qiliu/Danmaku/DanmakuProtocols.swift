import Compression
import CryptoKit
import Foundation

/// 四个平台弹幕的报文格式，只做编码和解析，不联网。与桌面 src-tauri/src/*_danmaku.rs 一一对应。
typealias DanmakuFrame = URLSessionWebSocketTask.Message

/// 解开一帧后要做的事。
enum DanmakuIncoming: Equatable {
  case connected
  case chat(ChatMessage)
  /// 协议要求立即回复，例如 Twitch 的 PONG。
  case reply(String)
}

/// 一次连接要用到的全部信息。
struct DanmakuSession {
  let url: URL
  /// 连上后依次发出。
  let hello: [DanmakuFrame]
  let heartbeat: DanmakuFrame
  let decode: (DanmakuFrame) throws -> [DanmakuIncoming]
}

private let brokenPacket = "弹幕数据包格式不正确"

extension Data {
  fileprivate func integer(at offset: Int, count: Int, littleEndian: Bool = false) -> Int {
    var value = 0
    for i in 0..<count {
      value = value << 8 | Int(self[startIndex + offset + (littleEndian ? count - 1 - i : i)])
    }
    return value
  }
  fileprivate mutating func append(integer value: Int, count: Int, littleEndian: Bool = false) {
    for i in 0..<count {
      append(UInt8(truncatingIfNeeded: value >> (8 * (littleEndian ? i : count - 1 - i))))
    }
  }
}

// MARK: - Bilibili

enum BiliDanmaku {
  static let headerLength = 16
  private static let maxInflated = 8 * 1024 * 1024

  static func session(url: URL, room: Int, token: String, device: String) throws -> DanmakuSession {
    let auth: [String: Any] = [
      "uid": 0, "roomid": room, "protover": 2, "platform": "web", "type": 2,
      "buvid": device, "key": token,
    ]
    let body = try JSONSerialization.data(withJSONObject: auth)
    return DanmakuSession(
      url: url, hello: [.data(encode(7, body))], heartbeat: .data(encode(2, Data())), decode: read)
  }

  static func encode(_ operation: Int, _ body: Data, version: Int = 1) -> Data {
    var packet = Data()
    packet.append(integer: headerLength + body.count, count: 4)
    packet.append(integer: headerLength, count: 2)
    packet.append(integer: version, count: 2)
    packet.append(integer: operation, count: 4)
    packet.append(integer: 1, count: 4)
    packet.append(body)
    return packet
  }

  static func read(_ frame: DanmakuFrame) throws -> [DanmakuIncoming] {
    guard case .data(let bytes) = frame else { return [] }
    var incoming = [DanmakuIncoming]()
    for (operation, body) in try packets(bytes) {
      let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
      if operation == 8 {
        let code = (json?["code"] as? NSNumber)?.intValue
        guard code == 0 else { throw Issue("弹幕认证未通过（状态 \(code ?? -1)）") }
        incoming.append(.connected)
      } else if operation == 5, let json, let chat = chat(json) {
        incoming.append(.chat(chat))
      }
    }
    return incoming
  }

  /// 一帧里可能连着多个包，压缩包解开后又是一串包。
  static func packets(_ frame: Data) throws -> [(Int, Data)] {
    var result = [(Int, Data)]()
    try split(Data(frame), mayInflate: true, into: &result)
    return result
  }

  private static func split(_ data: Data, mayInflate: Bool, into result: inout [(Int, Data)]) throws {
    var offset = 0
    while offset < data.count {
      guard data.count - offset >= headerLength else { throw Issue(brokenPacket) }
      let total = data.integer(at: offset, count: 4)
      let head = data.integer(at: offset + 4, count: 2)
      let version = data.integer(at: offset + 6, count: 2)
      let operation = data.integer(at: offset + 8, count: 4)
      guard head >= headerLength, total >= head, total <= data.count - offset else { throw Issue(brokenPacket) }
      let body = data.subdata(in: offset + head..<offset + total)
      if version == 2 && mayInflate {
        try split(try inflate(body), mayInflate: false, into: &result)
      } else if version == 0 || version == 1 {
        result.append((operation, body))
      } else {
        throw Issue("不支持的弹幕压缩方式（\(version)）")
      }
      offset += total
    }
  }

  /// zlib 数据：去掉两字节头后是 deflate；解出的内容有上限。
  private static func inflate(_ body: Data) throws -> Data {
    guard body.count > 2, body[body.startIndex] & 0x0f == 8 else { throw Issue(brokenPacket) }
    var output = Data()
    do {
      let filter = try OutputFilter(.decompress, using: .zlib) { (chunk: Data?) in
        guard let chunk else { return }
        if output.count + chunk.count > maxInflated { throw Issue(brokenPacket) }
        output.append(chunk)
      }
      try filter.write(body.dropFirst(2))
      try filter.finalize()
    } catch {
      throw Issue(brokenPacket)
    }
    return output
  }

  /// 从通知里取出观众打的字和醒目留言，其他通知（礼物、进场等）返回 `nil`。
  static func chat(_ notice: [String: Any]) -> ChatMessage? {
    guard let command = notice["cmd"] as? String else { return nil }
    if command.split(separator: ":").first == "DANMU_MSG" {
      guard let info = notice["info"] as? [Any], info.count > 1, let head = info[0] as? [Any],
        let text = info[1] as? String
      else { return nil }
      func positive(_ i: Int) -> Bool { i < head.count && ((head[i] as? NSNumber)?.intValue ?? 0) > 0 }
      let extra = head.count > 15 ? (head[15] as? [String: Any])?["extra"] : nil
      // 9：抽奖等自动发送；12：整条是一张表情贴图。
      return ChatMessage(text: text, automatic: positive(9) || positive(12), emotes: emotes(extra))
    }
    if command == "SUPER_CHAT_MESSAGE",
      let text = (notice["data"] as? [String: Any])?["message"] as? String
    {
      return ChatMessage(text: text)
    }
    return nil
  }

  /// `extra` 是通知里再套的一段 JSON 文本；只认 Bilibili 自己的图床。
  private static func emotes(_ extra: Any?) -> [String: String] {
    guard let text = extra as? String,
      let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
      let found = object["emots"] as? [String: Any]
    else { return [:] }
    var result = [String: String]()
    for (code, value) in found {
      guard let url = (value as? [String: Any])?["url"] as? String,
        let range = url.range(of: "://")
      else { continue }
      let address = url[range.upperBound...]
      let host = address.prefix { $0 != "/" }
      if host.hasSuffix(".hdslb.com") { result[code] = "https://" + address }
    }
    return result
  }

  /// 网页端对查询参数签名时使用的固定取字顺序。
  private static let wbiOrder = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, 27, 43, 5, 49, 33, 9, 42, 19, 29,
    28, 14, 39, 12, 38, 41, 13,
  ]

  static func wbiKey(_ imageURL: String, _ subURL: String) -> String? {
    func stem(_ url: String) -> Substring {
      (url.split(separator: "/").last ?? "").prefix { $0 != "." }
    }
    let raw = Array(String(stem(imageURL) + stem(subURL)).utf8)
    guard raw.count > wbiOrder.max()! else { return nil }
    return String(decoding: wbiOrder.map { raw[$0] }, as: UTF8.self)
  }

  /// 参数值都由本应用给出，只含数字和点，不需要转义。返回带 `w_rid` 的查询串。
  static func sign(_ query: [(String, String)], key: String, timestamp: Int) -> String {
    let joined = (query + [("wts", String(timestamp))]).sorted { $0.0 < $1.0 }
      .map { "\($0.0)=\($0.1)" }.joined(separator: "&")
    let digest = Insecure.MD5.hash(data: Data((joined + key).utf8))
    return joined + "&w_rid=" + digest.map { String(format: "%02x", $0) }.joined()
  }
}

// MARK: - 斗鱼

/// 报文是 STT 文本：`键@=值/`，外面套长度头。
enum DouyuDanmaku {
  private static let servers = [8506, 8505, 8504].map { URL(string: "wss://danmuproxy.douyu.com:\($0)/")! }

  /// 房间号只含数字，不需要转义。登录和进组可以连着发。
  static func session(room: String, attempt: Int) -> DanmakuSession {
    DanmakuSession(
      url: servers[attempt % servers.count],
      hello: [
        .data(packet("type@=loginreq/roomid@=\(room)/")),
        .data(packet("type@=joingroup/rid@=\(room)/gid@=-9999/")),
      ],
      heartbeat: .data(packet("type@=mrkl/")), decode: read)
  }

  static func packet(_ body: String) -> Data {
    let length = body.utf8.count + 9
    var data = Data()
    data.append(integer: length, count: 4, littleEndian: true)
    data.append(integer: length, count: 4, littleEndian: true)
    data.append(integer: 689, count: 2, littleEndian: true)
    data.append(contentsOf: [0, 0])
    data.append(contentsOf: body.utf8)
    data.append(0)
    return data
  }

  static func read(_ frame: DanmakuFrame) throws -> [DanmakuIncoming] {
    guard case .data(let bytes) = frame else { return [] }
    let data = Data(bytes)
    var offset = 0
    var incoming = [DanmakuIncoming]()
    while offset < data.count {
      guard data.count - offset >= 4 else { throw Issue(brokenPacket) }
      // 长度不含开头这 4 个字节。
      let total = data.integer(at: offset, count: 4, littleEndian: true)
      guard total >= 8, total + 4 <= data.count - offset else { throw Issue(brokenPacket) }
      var body = data.subdata(in: offset + 12..<offset + total + 4)
      if body.last == 0 { body.removeLast() }
      let text = String(decoding: body, as: UTF8.self)
      switch field(text, "type") {
      case "loginres": incoming.append(.connected)
      case "chatmsg":
        if let said = field(text, "txt") { incoming.append(.chat(ChatMessage(text: said))) }
      case "error": throw Issue("斗鱼弹幕服务器拒绝了请求（\(field(text, "code") ?? "")）")
      default: break
      }
      offset += total + 4
    }
    return incoming
  }

  private static func field(_ body: String, _ name: String) -> String? {
    let prefix = name + "@="
    guard let pair = body.split(separator: "/").first(where: { $0.hasPrefix(prefix) }) else { return nil }
    return pair.dropFirst(prefix.count)
      .replacingOccurrences(of: "@S", with: "/").replacingOccurrences(of: "@A", with: "@")
  }

  /// 正在进行的房间抽奖要观众发送的口令。
  static func password(_ response: [String: Any], now: TimeInterval) -> String? {
    let data = response["data"] as? [String: Any] ?? [:]
    let stop = (data["stop_at"] as? NSNumber)?.doubleValue ?? Double(data["stop_at"] as? String ?? "")
    guard let stop, stop + 30 >= now,
      let command = (data["join_condition"] as? [String: Any])?["command_content"] as? String
    else { return nil }
    let password = command.trimmingCharacters(in: .whitespacesAndNewlines)
    return password.isEmpty ? nil : password
  }
}

// MARK: - Twitch

/// 网页端使用的 IRC over WebSocket，只读账号不需要登录。
enum TwitchDanmaku {
  static func session(login: String) -> DanmakuSession {
    DanmakuSession(
      url: URL(string: "wss://irc-ws.chat.twitch.tv:443")!,
      hello: ["CAP REQ :twitch.tv/tags twitch.tv/commands", "NICK justinfan12345", "JOIN #\(login)"]
        .map { .string($0) },
      heartbeat: .string("PING :qiliu"), decode: read)
  }

  static func read(_ frame: DanmakuFrame) throws -> [DanmakuIncoming] {
    guard case .string(let text) = frame else { return [] }
    var incoming = [DanmakuIncoming]()
    for raw in text.split(whereSeparator: \.isNewline) {
      var line = Substring(raw)
      var tags = Substring()
      if line.hasPrefix("@"), let space = line.firstIndex(of: " ") {
        tags = line[line.index(after: line.startIndex)..<space]
        line = line[line.index(after: space)...]
      }
      if line.hasPrefix(":"), let space = line.firstIndex(of: " ") {
        line = line[line.index(after: space)...]
      }
      let command = line.prefix { $0 != " " }
      let rest = line.dropFirst(command.count + 1)
      switch command {
      case "PING": incoming.append(.reply("PONG \(rest)"))
      // 进入频道后服务器会先发房间设置。
      case "ROOMSTATE": incoming.append(.connected)
      case "RECONNECT": throw Issue("Twitch 聊天服务器要求重新连接")
      case "PRIVMSG":
        if let mark = rest.range(of: " :") {
          incoming.append(.chat(chat(tags, String(rest[mark.upperBound...]))))
        }
      default: break
      }
    }
    return incoming
  }

  private static func chat(_ tags: Substring, _ raw: String) -> ChatMessage {
    // `/me` 发言包在 CTCP ACTION 里。
    var said = raw
    if said.hasPrefix("\u{1}ACTION ") && said.hasSuffix("\u{1}") { said = String(said.dropFirst(8).dropLast()) }
    // `emotes` 标签按字符位置标出官方表情：`id:起-止,起-止/id:起-止`。
    let value = tags.split(separator: ";").first { $0.hasPrefix("emotes=") }?.dropFirst(7) ?? ""
    let ranges: [ClosedRange<Int>] = value.split(whereSeparator: { $0 == "/" || $0 == "," }).compactMap {
      let bounds = ($0.split(separator: ":").last ?? "").split(separator: "-").compactMap { Int($0) }
      return bounds.count == 2 && bounds[0] <= bounds[1] ? bounds[0]...bounds[1] : nil
    }
    let typed = said.unicodeScalars.enumerated().contains { index, scalar in
      !scalar.properties.isWhitespace && !ranges.contains { $0.contains(index) }
    }
    // `!` 开头的是给机器人的指令。
    return ChatMessage(text: said, automatic: !typed || said.hasPrefix("!"))
  }
}

// MARK: - 虎牙

/// 按主播 ID 订阅推送分组，数据用 Tars 编码。
enum HuyaDanmaku {
  /// 观众发言。
  static let chatURI = 1400

  static func session(presenter: Int) -> DanmakuSession {
    var request = TarsWriter()
    request.list(0, count: 2) {
      $0.string("live:\(presenter)", 0)
      $0.string("chat:\(presenter)", 0)
    }
    request.string("", 1)
    return DanmakuSession(
      url: URL(string: "wss://cdnws.api.huya.com/")!,
      hello: [.data(command(16, request.data))], heartbeat: .data(command(20, Data())), decode: read)
  }

  static func command(_ kind: Int, _ data: Data) -> Data {
    var writer = TarsWriter()
    writer.integer(kind, 0)
    writer.bytes(data, 1)
    return writer.data
  }

  static func read(_ frame: DanmakuFrame) throws -> [DanmakuIncoming] {
    guard case .data(let bytes) = frame else { return [] }
    var reader = TarsReader(bytes)
    let kind = try reader.integer(0) ?? 0
    var data = TarsReader(try reader.bytes(1) ?? Data())
    var incoming = [DanmakuIncoming]()
    switch kind {
    case 17:
      let code = try data.integer(0) ?? 0
      guard code == 0 else { throw Issue("虎牙弹幕订阅未通过（状态 \(code)）") }
      incoming.append(.connected)
    case 7:
      let uri = try data.integer(1) ?? 0
      if let body = try data.bytes(2) { append(uri, body, to: &incoming) }
    case 22:
      for _ in 0..<(try data.listCount(1) ?? 0) {
        try data.beginStruct(0)
        let uri = try data.integer(0) ?? 0
        if let body = try data.bytes(1) { append(uri, body, to: &incoming) }
        try data.finishStruct()
      }
    default: break
    }
    return incoming
  }

  /// 单条内容解不开就跳过，不因此断开连接。
  static func append(_ uri: Int, _ body: Data, to incoming: inout [DanmakuIncoming]) {
    guard uri == chatURI else { return }
    var reader = TarsReader(body)
    guard let content = try? reader.string(3) else { return }
    // 抽奖口令由平台以“系统消息”代发，发送者 ID 是 0。
    var sender = TarsReader(body)
    let id = (try? sender.beginStruct(0)) == nil ? nil : try? sender.integer(0)
    incoming.append(.chat(ChatMessage(text: stripEmotes(content), automatic: id == 0)))
  }

  /// 虎牙表情写作 `/{` 加两个字符，不是观众打的字。
  private static func stripEmotes(_ text: String) -> String {
    var parts = text.components(separatedBy: "/{")
    let first = parts.removeFirst()
    return parts.reduce(first) { $0 + String($1.dropFirst(2)) }
  }
}

private enum TarsType {
  static let byte = 0, short = 1, int = 2, long = 3, float = 4, double = 5, string1 = 6, string4 = 7
  static let map = 8, list = 9, structBegin = 10, structEnd = 11, zero = 12, simpleList = 13
}

struct TarsWriter {
  private(set) var data = Data()

  private mutating func head(_ type: Int, _ tag: Int) {
    if tag < 15 {
      data.append(UInt8(tag << 4 | type))
    } else {
      data.append(UInt8(15 << 4 | type))
      data.append(UInt8(tag))
    }
  }

  mutating func integer(_ value: Int, _ tag: Int) {
    if value == 0 { return head(TarsType.zero, tag) }
    let (type, count) = Int8(exactly: value) != nil ? (TarsType.byte, 1)
      : Int16(exactly: value) != nil ? (TarsType.short, 2)
      : Int32(exactly: value) != nil ? (TarsType.int, 4) : (TarsType.long, 8)
    head(type, tag)
    data.append(integer: value, count: count)
  }

  mutating func string(_ value: String, _ tag: Int) {
    let count = value.utf8.count
    head(count <= 255 ? TarsType.string1 : TarsType.string4, tag)
    data.append(integer: count, count: count <= 255 ? 1 : 4)
    data.append(contentsOf: value.utf8)
  }

  mutating func bytes(_ value: Data, _ tag: Int) {
    head(TarsType.simpleList, tag)
    head(TarsType.byte, 0)
    integer(value.count, 0)
    data.append(value)
  }

  mutating func list(_ tag: Int, count: Int, items: (inout TarsWriter) -> Void) {
    head(TarsType.list, tag)
    integer(count, 0)
    items(&self)
  }

  mutating func structure(_ tag: Int, fields: (inout TarsWriter) -> Void) {
    head(TarsType.structBegin, tag)
    fields(&self)
    head(TarsType.structEnd, 0)
  }
}

struct TarsReader {
  private let data: Data
  private var position = 0
  private var depth = 0
  private let broken = Issue(brokenPacket)

  init(_ data: Data) { self.data = Data(data) }

  private mutating func take(_ count: Int) throws -> Data {
    guard count >= 0, count <= data.count - position else { throw broken }
    defer { position += count }
    return data.subdata(in: position..<position + count)
  }

  private mutating func unsigned(_ count: Int) throws -> Int { try take(count).integer(at: 0, count: count) }

  private mutating func head() throws -> (tag: Int, type: Int) {
    let first = try unsigned(1)
    let tag = first >> 4
    return (tag == 15 ? try unsigned(1) : tag, first & 0x0f)
  }

  /// 停在目标字段的值之前，返回它的类型；没有这个字段返回 `nil`。
  private mutating func seek(_ tag: Int) throws -> Int? {
    while position < data.count {
      let start = position
      let next = try head()
      if next.type == TarsType.structEnd || next.tag >= tag {
        if next.tag == tag && next.type != TarsType.structEnd { return next.type }
        position = start
        return nil
      }
      try skip(next.type)
    }
    return nil
  }

  private mutating func value(_ type: Int) throws -> Int {
    switch type {
    case TarsType.zero: return 0
    case TarsType.byte: return Int(Int8(truncatingIfNeeded: try unsigned(1)))
    case TarsType.short: return Int(Int16(truncatingIfNeeded: try unsigned(2)))
    case TarsType.int: return Int(Int32(truncatingIfNeeded: try unsigned(4)))
    case TarsType.long: return try unsigned(8)
    default: throw broken
    }
  }

  private mutating func count() throws -> Int {
    guard let type = try seek(0) else { throw broken }
    let count = try value(type)
    guard count >= 0, count <= data.count else { throw broken }
    return count
  }

  private mutating func skip(_ type: Int) throws {
    switch type {
    case TarsType.byte: _ = try take(1)
    case TarsType.short: _ = try take(2)
    case TarsType.int, TarsType.float: _ = try take(4)
    case TarsType.long, TarsType.double: _ = try take(8)
    case TarsType.string1: _ = try take(try unsigned(1))
    case TarsType.string4: _ = try take(try unsigned(4))
    case TarsType.map, TarsType.list:
      let items = try count() * (type == TarsType.map ? 2 : 1)
      for _ in 0..<items { try skip(try head().type) }
    case TarsType.structBegin: try finishStruct()
    case TarsType.structEnd, TarsType.zero: break
    case TarsType.simpleList:
      _ = try head()
      _ = try take(try count())
    default: throw broken
    }
  }

  mutating func integer(_ tag: Int) throws -> Int? {
    guard let type = try seek(tag) else { return nil }
    return try value(type)
  }

  mutating func string(_ tag: Int) throws -> String? {
    guard let type = try seek(tag) else { return nil }
    guard type == TarsType.string1 || type == TarsType.string4 else { throw broken }
    return String(decoding: try take(try unsigned(type == TarsType.string1 ? 1 : 4)), as: UTF8.self)
  }

  mutating func bytes(_ tag: Int) throws -> Data? {
    guard let type = try seek(tag) else { return nil }
    guard type == TarsType.simpleList else { throw broken }
    _ = try head()
    return try take(try count())
  }

  mutating func listCount(_ tag: Int) throws -> Int? {
    guard let type = try seek(tag) else { return nil }
    guard type == TarsType.list else { throw broken }
    return try count()
  }

  mutating func beginStruct(_ tag: Int) throws {
    guard try seek(tag) == TarsType.structBegin else { throw broken }
  }

  /// 跳过当前结构剩下的字段，包括结束标记。
  mutating func finishStruct() throws {
    depth += 1
    defer { depth -= 1 }
    guard depth < 16 else { throw broken }
    while true {
      let next = try head()
      if next.type == TarsType.structEnd { return }
      try skip(next.type)
    }
  }
}
