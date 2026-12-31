import Foundation

enum DanmakuStatus: Equatable { case connecting, connected, interrupted }

/// 播放期间在后台收弹幕。界面只在面板打开时来读，记录只在内存里，换直播间就丢掉。
@MainActor
final class DanmakuFeed: ObservableObject {
  /// 当前在收的直播间；nil 表示没有可收的。
  @Published private(set) var room: String?
  private(set) var status = DanmakuStatus.connecting
  private var digest = DanmakuDigest()
  private var task: Task<Void, Never>?

  var emotes: [String: String] { digest.emotes }

  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

  func lines() -> [(line: DanmakuLine, age: Int)] {
    let now = now
    return digest.lines(now: now).map { ($0, Int(now - $0.firstSeen)) }
  }

  func watch(_ source: Source?) {
    guard source?.id != room else { return }
    task?.cancel()
    task = nil
    digest = DanmakuDigest()
    status = .connecting
    let target = source.flatMap(DanmakuRoom.init)
    room = target == nil ? nil : source?.id
    guard let target, let id = room else { return }
    #if DEBUG
      if ProcessInfo.processInfo.arguments.contains("-danmakuFixture") {
        fillFixture()
        return
      }
      if ProcessInfo.processInfo.arguments.contains("-uiTest"),
        !ProcessInfo.processInfo.arguments.contains("-playSource")
      {
        return
      }
    #endif
    task = Task { [weak self] in
      await withTaskGroup(of: Void.self) { group in
        group.addTask {
          await DanmakuConnection.receive(target) { [weak self] event in self?.apply(event, room: id) }
        }
        if target.kind == .douyu {
          group.addTask {
            while !Task.isCancelled {
              if let password = await target.password() { await self?.mute(password, room: id) }
              try? await Task.sleep(for: .seconds(30))
            }
          }
        }
      }
    }
  }

  private func apply(_ event: DanmakuEvent, room id: String) {
    guard id == room else { return }
    switch event {
    case .connected: status = .connected
    case .disconnected: status = .interrupted
    case .chat(let messages):
      let now = now
      for message in messages { digest.push(message, now: now) }
    }
  }

  private func mute(_ password: String?, room id: String) {
    if id == room { digest.mute(password) }
  }

  #if DEBUG
    /// 离线查看界面用的演示记录。
    private func fillFixture() {
      status = .connected
      let start = now
      let script: [(Int, String, Int)] = [
        (130, "刚进来，今天播什么", 1), (128, "晚上好", 2), (70, "这首歌叫什么名字？", 1), (68, "声音有点小", 1),
        (30, "牛逼", 5), (28, "左下角那颗电容鼓包了", 1), (8, "好耶", 2), (6, "下一台修录音机吧", 1),
      ]
      for (age, text, count) in script {
        for _ in 0..<count { digest.push(ChatMessage(text: text), now: start - Double(age)) }
      }
    }
  #endif
}
