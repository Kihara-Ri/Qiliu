import Foundation

// 与桌面 Rust 单测对应。无网络；传入直播间链接时另做一次实连检查：
// swiftc ios/Qiliu/{Sources,Resolver}.swift ios/Qiliu/Model/{Source+Display,ChannelLogos,LiveWatchState,AnchorSearchRanking,TVDirectoryNavigation,TVCustomSources,TVPublicSources,PlaybackDiagnosis,TVAvailability}.swift \
//   ios/Qiliu/Danmaku/{DanmakuDigest,DanmakuProtocols,DanmakuConnection,DanmakuBox}.swift ios/Tests/{TVDirectoryTestSupport,DanmakuTests}.swift -o /tmp/qiliu-danmaku && /tmp/qiliu-danmaku [链接…]

private func check(_ condition: Bool, _ message: String, line: Int = #line) {
  if !condition { fatalError("第 \(line) 行：\(message)") }
}

private func say(_ text: String) -> ChatMessage { ChatMessage(text: text) }

private func shown(_ digest: inout DanmakuDigest, _ now: TimeInterval) -> [String] {
  digest.lines(now: now).map { "\($0.text)×\($0.count)" }
}

private func digestTests() {
  var digest = DanmakuDigest()
  for text in ["666", "66666", "６６６", "加油", "加油加油！", "加油 [赞]", "有声音了", "有声音了！！"] {
    check(digest.push(say(text), now: 0), text)
  }
  check(shown(&digest, 0) == ["666×3", "加油×3", "有声音了×2"], "刷屏合并 \(shown(&digest, 0))")

  digest = DanmakuDigest()
  for text in ["比分 2:1", "比分 1:2", "[这是一段放在方括号里的完整说明文字]"] { digest.push(say(text), now: 0) }
  check(digest.lines(now: 0).count == 3, "不同的话分开")

  digest = DanmakuDigest()
  for text in ["", "  ", "[赞][赞]", "[2026某某音律联觉昔时我见_托腮微笑]", "。。。", "😂😂"] {
    check(!digest.push(say(text), now: 0), "噪声 \(text)")
  }
  check(!digest.push(ChatMessage(text: "抽奖口令", automatic: true), now: 0), "自动发送")
  check(digest.push(say("？？？"), now: 0), "问号保留")

  digest = DanmakuDigest()
  for text in ["好运来", "晚上好", "好运来！"] { digest.push(say(text), now: 0) }
  digest.mute("好运来")
  check(!digest.push(say("好运来"), now: 0), "口令屏蔽")
  check(shown(&digest, 0) == ["晚上好×1"], "已记下的口令去掉")
  digest.mute(nil)
  check(digest.push(say("好运来"), now: 0), "抽奖结束")

  digest = DanmakuDigest()
  for text in ["牛逼", "牛逼", "牛逼", "太牛逼了", "刚才为什么突然没有声音了？", "左下角那颗电容鼓包了", "下一台修录音机", "啊", "哦"] {
    digest.push(say(text), now: 0)
  }
  check(digest.lines(now: 0).map(\.text) == ["牛逼", "刚才为什么突然没有声音了？", "左下角那颗电容鼓包了", "下一台修录音机"], "人多时取四条")

  digest = DanmakuDigest()
  let first = ["一一二", "二二三", "三三四", "四四五", "五五六七"]
  for text in first { digest.push(say(text), now: 0) }
  let before = digest.lines(now: 20).map(\.text)
  check(before.count == 4, "定下四条")
  for text in first + ["五五六七"] { digest.push(say(text), now: 21) }
  let later = digest.lines(now: 45).map(\.text)
  check(Array(later.prefix(4)) == before && later.count == 5, "已定的不换位置")

  digest = DanmakuDigest()
  for at in [0.0, 59, 61] { digest.push(say("加油"), now: at) }
  check(shown(&digest, 62) == ["加油×2", "加油×1"], "每分钟另起一条")
  check(digest.lines(now: 180).count == 1 && digest.lines(now: 241).isEmpty, "三分钟后忘记")
}

private func protocolTests() throws {
  // Bilibili：压缩帧里连着两条；损坏的帧报错而不崩溃。
  func notice(_ text: String) -> Data {
    try! JSONSerialization.data(withJSONObject: [
      "cmd": "DANMU_MSG", "info": [[0, 1, 25, 0, 0, 0, 0, "", 0, 0, 0, "", 0], text],
    ])
  }
  let inner = BiliDanmaku.encode(5, notice("一")) + BiliDanmaku.encode(5, notice("二"))
  // zlib 头 + deflate；解压端不校验尾部的 Adler-32。
  let deflated = Data([0x78, 0x9c]) + (try (inner as NSData).compressed(using: .zlib) as Data)
  let frame = BiliDanmaku.encode(5, deflated, version: 2)
  check(try BiliDanmaku.read(.data(frame)) == [.chat(say("一")), .chat(say("二"))], "压缩帧")
  var short = BiliDanmaku.encode(5, Data("{}".utf8))
  short[5] = 0
  var long = BiliDanmaku.encode(5, Data("{}".utf8))
  long[0] = 0xff
  for broken in [Data(count: 5), Data(count: 16), short, long, BiliDanmaku.encode(5, Data("nozlib".utf8), version: 2)] {
    check((try? BiliDanmaku.read(.data(broken))) == nil, "损坏帧 \(broken.count)")
  }
  let extra = #"{"emots":{"[dog]":{"url":"http://i0.hdslb.com/bfs/live/dog.png"},"[外链]":{"url":"http://example.com/x.png"}}}"#
  var head: [Any] = Array(repeating: 0, count: 15)
  head.append(["extra": extra])
  check(BiliDanmaku.chat(["cmd": "DANMU_MSG:4:0", "info": [head, "好[dog]"]])?.emotes
    == ["[dog]": "https://i0.hdslb.com/bfs/live/dog.png"], "表情图只认 B 站图床")
  check(BiliDanmaku.chat(["cmd": "SEND_GIFT"]) == nil, "礼物忽略")
  let key = BiliDanmaku.wbiKey(
    "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png",
    "https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png")
  check(key == "ea1db124af3c7062474693fa704f4ff8", "签名密钥")
  check(BiliDanmaku.sign([("foo", "114"), ("bar", "514"), ("zab", "1919810")], key: key!, timestamp: 1_702_204_169)
    .hasSuffix("w_rid=8f6f2b5b3d485fe1886cec6a0be8c5d4"), "签名")

  // 斗鱼
  let douyu = ["type@=loginres/userid@=1/", "type@=dgb/gfid@=1/", "type@=chatmsg/rid@=1/txt@=比分 2@S1 @A主播/"]
    .reduce(Data()) { $0 + DouyuDanmaku.packet($1) }
  check(try DouyuDanmaku.read(.data(douyu)) == [.connected, .chat(say("比分 2/1 @主播"))], "斗鱼")
  let whole = DouyuDanmaku.packet("type@=chatmsg/txt@=好/")
  for broken in [whole.prefix(3), whole.prefix(10), Data(count: 12), Data(repeating: 0xff, count: 12)] {
    check((try? DouyuDanmaku.read(.data(Data(broken)))) == nil, "斗鱼损坏包")
  }
  check(DouyuDanmaku.password(["data": ["stop_at": 100, "join_condition": ["command_content": " 好运 "]]], now: 120) == "好运", "口令")
  check(DouyuDanmaku.password(["data": ["stop_at": 100, "join_condition": ["command_content": "好运"]]], now: 131) == nil, "抽奖过期")

  // Twitch
  func said(_ tags: String, _ text: String) throws -> ChatMessage? {
    guard case .chat(let chat) = try TwitchDanmaku.read(.string("@\(tags) :a!a@a.tmi.twitch.tv PRIVMSG #abc :\(text)\r\n")).first
    else { return nil }
    return chat
  }
  check(try said("emotes=", "nice : one") == say("nice : one"), "Twitch 正文")
  check(try said("emotes=25:0-4,6-10", "Kappa Kappa")?.automatic == true, "纯表情")
  check(try said("emotes=25:0-4", "Kappa what")?.automatic == false, "表情加文字")
  check(try said("emotes=", "!uptime")?.automatic == true, "机器人指令")
  check(try said("emotes=", "\u{1}ACTION waves\u{1}")?.text == "waves", "/me")
  check(try TwitchDanmaku.read(.string("PING :tmi.twitch.tv\r\n@room-id=1 :tmi.twitch.tv ROOMSTATE #abc\r\n"))
    == [.reply("PONG :tmi.twitch.tv"), .connected], "PING")

  // 虎牙
  func body(_ text: String, sender: Int = 42) -> Data {
    var writer = TarsWriter()
    writer.structure(0) { $0.integer(sender, 0) }
    writer.string(text, 3)
    return writer.data
  }
  var single = TarsWriter()
  single.integer(5, 0)
  single.integer(1400, 1)
  single.bytes(body("你好/{dx"), 2)
  check(try HuyaDanmaku.read(.data(HuyaDanmaku.command(7, single.data))) == [.chat(say("你好"))], "虎牙单条")
  var group = TarsWriter()
  group.string("chat:1", 0)
  group.list(1, count: 3) { list in
    for (uri, text) in [(1400, "一"), (6501, "礼物"), (1400, "二")] {
      list.structure(0) {
        $0.integer(uri, 0)
        $0.bytes(body(text), 1)
        $0.integer(9, 2)
      }
    }
  }
  check(try HuyaDanmaku.read(.data(HuyaDanmaku.command(22, group.data))) == [.chat(say("一")), .chat(say("二"))], "虎牙分组")
  var lottery = [DanmakuIncoming]()
  HuyaDanmaku.append(1400, body("我抽到了顺利签", sender: 0), to: &lottery)
  check(lottery == [.chat(ChatMessage(text: "我抽到了顺利签", automatic: true))], "虎牙系统口令")
  check((try? HuyaDanmaku.read(.data(Data([0xff])))) == nil, "虎牙损坏帧")
}

private func windowAndLinkTests() throws {
  let area = CGSize(width: 800, height: 390)
  let box = DanmakuBox(right: 16, top: 68, width: 320, height: 238)
  check(box.fitted(in: area) == box, "默认位置")
  check(box.changed(by: CGSize(width: -2000, height: 2000), resize: false, in: area).fitted(in: area)
    == DanmakuBox(right: 472, top: 144, width: 320, height: 238), "拖出边界")
  let resized = box.changed(by: CGSize(width: -40, height: 20), resize: true, in: area)
  check(resized == DanmakuBox(right: 56, top: 68, width: 280, height: 258), "缩放时左边不动 \(resized)")

  for (input, id) in [
    ("看看这个直播间https://live.bilibili.com/5050?from=share，一起来", "https://live.bilibili.com/5050"),
    ("【虎牙】主播在播 huya.com/998。", "https://www.huya.com/998"),
    ("http://www.douyu.com/9999", "https://www.douyu.com/9999"),
    ("https://www.bilibili.com/blackboard/live/a.html?cid=123", "https://live.bilibili.com/123"),
    ("复制打开 https://v.douyin.com/abc123/ 看直播", "https://v.douyin.com/abc123/"),
    ("twitch.tv/Jankos", "https://www.twitch.tv/jankos"),
  ] {
    check(try Source.parse(input).id == id, "\(input) → \((try? Source.parse(input))?.id ?? "失败")")
  }
  for bad in ["原神主播", "https://example.com/room", "http://example.com/a.m3u8", "https://huya.com.evil.example/1", ""] {
    check((try? Source.parse(bad)) == nil, "应拒绝 \(bad)")
  }
}

private func live(_ link: String) async {
  guard let source = try? Source.parse(link), let room = DanmakuRoom(source) else {
    print("\(link)：没有弹幕")
    return
  }
  let box = Box()
  let task = Task {
    await DanmakuConnection.receive(room) { event in
      switch event {
      case .connected: box.connected += 1
      case .disconnected(let reason): box.drops.append(reason)
      case .chat(let messages):
        box.raw += messages.count
        for message in messages { box.digest.push(message, now: ProcessInfo.processInfo.systemUptime) }
      }
    }
  }
  try? await Task.sleep(for: .seconds(45))
  task.cancel()
  await MainActor.run {
    let lines = box.digest.lines(now: ProcessInfo.processInfo.systemUptime)
    print("\(link)\n  连接 \(box.connected) 次，弹幕 \(box.raw) 条，显示 \(lines.count) 行，表情 \(box.digest.emotes.count)，断开 \(box.drops)")
    for line in lines.suffix(3) { print("    \(line.text) ×\(line.count)") }
    let title = Task { try? await Resolver.resolve(source) }
    Task { print("  标题：\((await title.value)?.headline ?? "（解析失败）")") }
  }
}

@MainActor private final class Box {
  var connected = 0, raw = 0
  var drops = [String]()
  var digest = DanmakuDigest()
  nonisolated init() {}
}

@main enum DanmakuTests {
  static func main() async throws {
    digestTests()
    try protocolTests()
    try windowAndLinkTests()
    print("弹幕与链接解析测试通过")
    let rooms = Array(CommandLine.arguments.dropFirst())
    if !rooms.isEmpty {
      await withTaskGroup(of: Void.self) { group in
        for room in rooms { group.addTask { await live(room) } }
      }
      try await Task.sleep(for: .seconds(10))
    }
  }
}
