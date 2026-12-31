import Foundation
import Network

/// 各平台弹幕共用的 WebSocket 接收：认证、心跳、静默判定和重连。断线只影响弹幕，不影响播放。
enum DanmakuEvent {
  case connected
  case chat([ChatMessage])
  case disconnected(String)
}

/// 各平台查房间号的方式不同；查到后记住，重连时不再重复查。
actor DanmakuRoom {
  enum Kind { case bilibili, huya, douyu, twitch }
  nonisolated let kind: Kind
  private let slug: String
  private var roomID: String?

  static func kind(of source: Source) -> Kind? {
    if !source.lines.isEmpty { return nil }
    switch URL(string: source.id)?.host {
    case "live.bilibili.com": return .bilibili
    case "www.huya.com": return .huya
    case "www.douyu.com": return .douyu
    case "www.twitch.tv": return .twitch
    default: return nil
    }
  }

  init?(_ source: Source) {
    guard let kind = Self.kind(of: source), let url = URL(string: source.id) else { return nil }
    self.kind = kind
    slug = url.lastPathComponent
  }

  private func identifier() async throws -> String {
    if let roomID { return roomID }
    let found: String
    switch kind {
    case .bilibili:
      // 链接里可能是短号，弹幕服务器只认真实房间号。
      found = try await Resolver.json(
        "https://api.live.bilibili.com/room/v1/Room/get_info?room_id=\(slug)",
        headers: ["Referer": "https://live.bilibili.com/"]
      ).obj("data").str("room_id")
    case .huya:
      let info = try await Resolver.json(
        "https://mp.huya.com/cache.php?m=Live&do=profileRoom&roomid=\(slug)&showSecret=1",
        headers: ["Referer": "https://www.huya.com/"]
      ).obj("data")
      let presenter = info.obj("profileInfo").str("uid")
      found = presenter.isEmpty ? info.obj("liveData").str("uid") : presenter
    case .douyu: found = try await Resolver.douyuRoomID(slug)
    case .twitch: found = slug.lowercased()
    }
    let valid = kind == .twitch
      ? !found.isEmpty && found.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
      : (Int(found) ?? 0) > 0
    guard valid else { throw Issue("没有查到直播间编号") }
    roomID = found
    return found
  }

  func session(attempt: Int) async throws -> DanmakuSession {
    let id = try await identifier()
    switch kind {
    case .bilibili: return try await bilibili(Int(id)!, attempt: attempt)
    case .huya: return HuyaDanmaku.session(presenter: Int(id)!)
    case .douyu: return DouyuDanmaku.session(room: id, attempt: attempt)
    case .twitch: return TwitchDanmaku.session(login: id)
    }
  }

  /// 匿名接收，不带登录 Cookie；每次重连都换新令牌。
  private func bilibili(_ room: Int, attempt: Int) async throws -> DanmakuSession {
    let headers = ["Referer": "https://live.bilibili.com/"]
    // nav 在未登录时返回 -101，但仍带有签名密钥。
    let nav = try await Resolver.json("https://api.bilibili.com/x/web-interface/nav", headers: headers)
      .obj("data").obj("wbi_img")
    guard let key = BiliDanmaku.wbiKey(nav.str("img_url"), nav.str("sub_url")) else {
      throw Issue("Bilibili 没有返回签名密钥")
    }
    let device = try await Resolver.json("https://api.bilibili.com/x/frontend/finger/spi", headers: headers)
      .obj("data").str("b_3")
    let query = BiliDanmaku.sign(
      [("id", String(room)), ("type", "0"), ("web_location", "444.8")], key: key,
      timestamp: Int(Date().timeIntervalSince1970))
    let response = try await Resolver.json(
      "https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo?" + query, headers: headers)
    guard response.str("code") == "0" else { throw Issue("Bilibili 拒绝了弹幕请求（状态 \(response.str("code"))）") }
    let data = response.obj("data")
    let urls = data.rows("host_list").compactMap { host -> URL? in
      let name = host.str("host")
      guard name.hasSuffix(".bilibili.com") else { return nil }
      return URL(string: "wss://\(name):\(Int(host.str("wss_port")) ?? 443)/sub")
    }
    let token = data.str("token")
    guard !urls.isEmpty, !token.isEmpty else { throw Issue("Bilibili 没有返回弹幕服务器") }
    return try BiliDanmaku.session(url: urls[attempt % urls.count], room: room, token: token, device: device)
  }

  /// 只有斗鱼需要另外查抽奖口令；其他平台在弹幕里就有标记。外层 `nil` 表示这次没查到结果。
  func password() async -> String?? {
    guard kind == .douyu, let id = try? await identifier(),
      let response = try? await Resolver.json(
        "https://www.douyu.com/member/lottery/activity_info?room_id=\(id)")
    else { return nil }
    return .some(DouyuDanmaku.password(response, now: Date().timeIntervalSince1970))
  }
}

enum DanmakuConnection {
  /// 一直运行到任务取消。
  static func receive(_ room: DanmakuRoom, emit: @escaping @MainActor (DanmakuEvent) -> Void) async {
    var failures = 0
    var attempt = 0
    while !Task.isCancelled {
      var connected = false
      do {
        let session = try await room.session(attempt: attempt)
        attempt += 1
        try await run(session) { event in
          if case .connected = event { connected = true }
          await emit(event)
        }
      } catch {
        if Task.isCancelled { return }
        await emit(.disconnected(error.localizedDescription))
      }
      failures = connected ? 0 : failures + 1
      do {
        try await Task.sleep(for: .seconds(min(1 << min(failures, 6), 60)))
      } catch { return }
    }
  }

  /// 跑完一次连接，断开时抛出原因。
  private static func run(_ session: DanmakuSession, emit: (DanmakuEvent) async -> Void) async throws {
    let socket = DanmakuSocket(session.url)
    let heard = Heard()
    // 心跳每次都有回应，超过 70 秒什么都没收到就是断了；连不上也由这里结束。
    let watchdog = Task {
      var beat = 0
      while !Task.isCancelled {
        try await Task.sleep(for: .seconds(5))
        if await heard.silence > 70 {
          socket.close()
          return
        }
        beat += 5
        if beat >= 30 {
          beat = 0
          try await socket.send(session.heartbeat)
        }
      }
    }
    defer {
      watchdog.cancel()
      socket.close()
    }
    try await withTaskCancellationHandler {
      for message in session.hello { try await socket.send(message) }
      while true {
        let frame = try await socket.receive()
        await heard.now()
        var chats = [ChatMessage]()
        for item in try session.decode(frame) {
          switch item {
          case .connected: await emit(.connected)
          case .chat(let chat): chats.append(chat)
          case .reply(let text): try await socket.send(.string(text))
          }
        }
        if !chats.isEmpty { await emit(.chat(chats)) }
      }
    } onCancel: {
      socket.close()
    }
  }

  private actor Heard {
    private var last = ProcessInfo.processInfo.systemUptime
    func now() { last = ProcessInfo.processInfo.systemUptime }
    var silence: TimeInterval { ProcessInfo.processInfo.systemUptime - last }
  }
}

/// 用 Network 框架收发 WebSocket。`URLSessionWebSocketTask` 会协商 permessage-deflate，
/// 虎牙的服务器按它发来的帧会被系统当作协议错误断开；这里不协商压缩。
private final class DanmakuSocket: Sendable {
  private let connection: NWConnection

  init(_ url: URL) {
    let options = NWProtocolWebSocket.Options()
    options.autoReplyPing = true
    options.maximumMessageSize = 8 * 1024 * 1024
    options.setAdditionalHeaders([("User-Agent", Resolver.agent)])
    let parameters = url.scheme == "ws" ? NWParameters.tcp : NWParameters.tls
    parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
    connection = NWConnection(to: .url(url), using: parameters)
    connection.start(queue: .global(qos: .utility))
  }

  func close() { connection.cancel() }

  /// 连接还没建立时由系统排队，建立后依次发出。
  func send(_ frame: DanmakuFrame) async throws {
    let data: Data
    let opcode: NWProtocolWebSocket.Opcode
    switch frame {
    case .data(let bytes): (data, opcode) = (bytes, .binary)
    case .string(let text): (data, opcode) = (Data(text.utf8), .text)
    @unknown default: return
    }
    let context = NWConnection.ContentContext(
      identifier: "danmaku", metadata: [NWProtocolWebSocket.Metadata(opcode: opcode)])
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      connection.send(
        content: data, contentContext: context, isComplete: true,
        completion: .contentProcessed { error in
          if let error { done.resume(throwing: error) } else { done.resume() }
        })
    }
  }

  func receive() async throws -> DanmakuFrame {
    while true {
      let frame: DanmakuFrame? = try await withCheckedThrowingContinuation { done in
        connection.receiveMessage { data, context, _, error in
          if let error { return done.resume(throwing: error) }
          let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
            as? NWProtocolWebSocket.Metadata
          switch metadata?.opcode {
          case .binary: done.resume(returning: .data(data ?? Data()))
          case .text: done.resume(returning: .string(String(decoding: data ?? Data(), as: UTF8.self)))
          case .ping, .pong, .cont: done.resume(returning: nil)
          default: done.resume(throwing: Issue("弹幕服务器关闭了连接"))
          }
        }
      }
      if let frame { return frame }
    }
  }
}
