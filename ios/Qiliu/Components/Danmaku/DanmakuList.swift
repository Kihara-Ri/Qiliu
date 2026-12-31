import SwiftUI

/// 弹幕列表：新弹幕逐条滑入；往上翻时列表保持不动，只提示有新弹幕。
struct DanmakuList: View {
  @ObservedObject var feed: DanmakuFeed
  let size: Double
  @Environment(\.qiliuPalette) var palette
  @Environment(\.accessibilityReduceMotion) var reduced
  @StateObject private var pictures = DanmakuEmotes()
  @State private var shown = [Row]()
  @State private var status = DanmakuStatus.connecting
  /// 列表跟着最新一条；往上翻后停止。
  @State private var following = true
  @State private var hasNew = false

  struct Row: Identifiable, Equatable {
    let id: Int
    let text: String
    let count: Int
    let heading: String
  }

  var body: some View {
    ScrollViewReader { scroll in
      GeometryReader { viewport in
        ScrollView {
          VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
              VStack(alignment: .leading, spacing: 4) {
                if index == 0 || shown[index - 1].heading != row.heading {
                  Text(row.heading)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                }
                line(row)
              }
              .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Color.clear.frame(height: 1).id("end")
          }
          .padding(.horizontal, 10)
          .padding(.bottom, 8)
          .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .bottomLeading)
          .background(
            GeometryReader { content in
              Color.clear.preference(
                key: DanmakuEndKey.self,
                value: content.frame(in: .named("danmaku")).maxY - viewport.size.height)
            })
        }
        .coordinateSpace(name: "danmaku")
        .onPreferenceChange(DanmakuEndKey.self) { distance in
          if distance < 24 && !following {
            following = true
            hasNew = false
          }
        }
        .simultaneousGesture(
          DragGesture(minimumDistance: 8).onChanged { value in
            if value.translation.height > 24 { following = false }
          }
        )
        .onChange(of: viewport.size) { _, _ in if following { scroll.scrollTo("end", anchor: .bottom) } }
        .onChange(of: size) { _, _ in if following { scroll.scrollTo("end", anchor: .bottom) } }
      }
      .overlay {
        if shown.isEmpty {
          Text(emptyMessage)
            .font(.system(size: 14))
            .foregroundStyle(palette.muted)
            .multilineTextAlignment(.center)
            .padding(20)
        }
      }
      .overlay(alignment: .bottom) {
        if hasNew {
          Button {
            following = true
            hasNew = false
            refresh(all: true)
            scroll.scrollTo("end", anchor: .bottom)
          } label: {
            Label("有新弹幕", systemImage: "arrow.down")
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(palette.ground)
              .padding(.horizontal, 14)
              .frame(minHeight: 36)
              .background(palette.ink, in: RoundedRectangle(cornerRadius: 10))
          }
          .padding(.bottom, 10)
        }
      }
      .task(id: feed.room) {
        shown = []
        following = true
        hasNew = false
        // 打开时已有的记录一起出现，之后的逐条进来。
        refresh(all: true)
        scroll.scrollTo("end", anchor: .bottom)
        while !Task.isCancelled {
          let waiting = refresh(all: false)
          if following { withAnimation(animation) { scroll.scrollTo("end", anchor: .bottom) } }
          let pause = waiting > 1 ? min(0.6, 1.5 / Double(waiting)) : 1.5
          try? await Task.sleep(for: .seconds(pause))
        }
      }
    }
    .accessibilityIdentifier("danmakuList")
  }

  private var animation: Animation? { reduced ? nil : .smooth(duration: 0.36) }

  private var emptyMessage: String {
    switch status {
    case .connecting: return "正在连接弹幕…"
    case .connected: return "最近 3 分钟没有人发弹幕。"
    case .interrupted: return "弹幕连接断开了，直播不受影响。正在自动重连。"
    }
  }

  /// 返回这次读到时还在排队的条数。
  @discardableResult
  private func refresh(all: Bool) -> Int {
    status = feed.status
    let lines = feed.lines()
    let newest = shown.map(\.id).max() ?? -1
    guard following else {
      if lines.contains(where: { $0.line.id > newest }) { hasNew = true }
      return 0
    }
    let waiting = lines.filter { $0.line.id > newest }
    let limit = all ? Int.max : waiting.first?.line.id ?? newest
    let next = lines.filter { $0.line.id <= limit }.map {
      Row(id: $0.line.id, text: $0.line.text, count: $0.line.count,
        heading: $0.age < 60 ? "刚刚" : "\($0.age / 60) 分钟前")
    }
    if next != shown { withAnimation(all ? nil : animation) { shown = next } }
    pictures.load(feed.emotes, used: next.map(\.text), height: size * 1.35)
    return all ? 0 : waiting.count
  }

  /// 多人同说的话和简短感叹单独一种样子，列表不至于一个调子。
  private func line(_ row: Row) -> some View {
    let hot = row.count >= 3
    let shout = !hot && row.text.count <= 4
    let scale = hot ? 1.15 : shout ? 1.2 : 1
    return HStack(spacing: 6) {
      words(row.text)
        .font(.system(size: size * scale, weight: hot || shout ? .bold : .regular))
        .foregroundStyle(hot ? palette.onAccent : palette.ink)
        .padding(.horizontal, 11)
        .padding(.vertical, 4)
        .background(hot ? palette.accent : palette.fillStrong, in: RoundedRectangle(cornerRadius: 13))
        .contextMenu {
          Button { UIPasteboard.general.string = row.text } label: { Label("复制", systemImage: "doc.on.doc") }
        }
      if row.count > 1 {
        Text("×\(row.count)")
          .font(.system(size: size * (hot ? 1 : 0.8), weight: .bold).monospacedDigit())
          .foregroundStyle(palette.accent)
      }
    }
    .accessibilityElement(children: .combine)
  }

  /// 有图的表情代码换成图片，没拿到图时仍显示代码。
  private func words(_ content: String) -> Text {
    var result = Text(verbatim: "")
    var plain = ""
    var rest = Substring(content)
    while let open = rest.firstIndex(of: "["), let close = rest[open...].firstIndex(of: "]") {
      let code = String(rest[open...close])
      if let image = pictures.image(for: feed.emotes[code]) {
        plain += rest[..<open]
        result = result + Text(verbatim: plain) + Text(Image(uiImage: image)).baselineOffset(-size * 0.3)
        plain = ""
      } else {
        plain += rest[...close]
      }
      rest = rest[rest.index(after: close)...]
    }
    return result + Text(verbatim: plain + rest)
  }
}

private struct DanmakuEndKey: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
