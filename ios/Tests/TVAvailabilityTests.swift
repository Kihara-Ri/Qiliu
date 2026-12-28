import Foundation

@main
struct TVAvailabilityTests {
  static func main() {
    var count = 0
    func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label)
      count += 1
    }
    let now = Date()
    let url = URL(string: "https://example.invalid/a.m3u8")!
    let source = Source(title: "测试台", id: "iptv:Fixture.cn", lines: [url], country: "CN")
    func record(_ result: PlaybackDiagnosis, age: TimeInterval = 0) -> [String: TVAvailability.Record] {
      [TVDirectoryCatalog.identity(source): .init(reason: TVAvailability.reason(for: result)!, lines: source.lines,
        date: now.addingTimeInterval(-age), fromProbe: false)]
    }

    for channel in Source.tv {
      expect(TVAvailability.current(channel, in: [:]) == TVAvailability.scrambled, "Scrambled CCTV route is always blocked")
    }
    let mixed = Source(title: "x", id: "iptv:CCTV1.cn", lines: Source.tv[0].lines + [url])
    expect(TVAvailability.blocked(mixed) == nil, "Another route keeps the channel playable")
    expect(TVAvailability.blocked(Source(title: "x", id: "https://www.huya.com/1")) == nil, "Rooms are never blocked")

    expect(TVAvailability.current(source, in: [:]) == nil, "Unknown is not unavailable")
    expect(TVAvailability.current(source, in: record(.http(404)), now: now)?.label == "线路已失效", "Recorded reason")
    expect(TVAvailability.current(source, in: record(.timeout, age: TVAvailability.lifetime + 1), now: now) == nil, "Records expire")
    var moved = source
    moved.lines = [URL(string: "https://example.invalid/b.m3u8")!]
    expect(TVAvailability.current(moved, in: record(.http(404)), now: now) == nil, "A changed route needs fresh evidence")

    expect(TVAvailability.reason(for: .videoMissing)?.label == "只有声音", "Audio only")
    expect(TVAvailability.reason(for: .corrupt)?.label == "画面异常", "Undecodable picture")
    expect(TVAvailability.reason(for: .http(403))?.label == "源站拒绝访问", "403 is not called a region block")
    let offline = PlaybackDiagnosis.classify(error: NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet))
    expect(TVAvailability.reason(for: offline) == nil, "Being offline does not condemn a channel")
    expect(TVAvailability.reason(for: .stalled) == nil && TVAvailability.reason(for: .videoDecoded) == nil, "Played before or fine")

    expect(TVAvailability.probeReason([.http(500)])?.label == "源站故障", "Explicit server failure")
    expect(TVAvailability.probeReason([.http(404), .manifestReachable("ok")]) == nil, "One readable route is enough")
    expect(TVAvailability.probeReason([.http(403)]) == nil && TVAvailability.probeReason([.timeout]) == nil, "Ambiguous probe left to playback")
    expect(TVAvailability.probeReason([]) == nil, "No evidence")

    let suite = "QiliuTVAvailabilityTest." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    TVAvailability.save(record(.http(404)), store: store)
    expect(TVAvailability.current(source, in: TVAvailability.read(store: store))?.label == "线路已失效", "Survives relaunch")
    expect(TVAvailability.read(store: store, now: now.addingTimeInterval(TVAvailability.lifetime + 5)).isEmpty, "Stale records dropped on read")
    print("\(count) TV availability contracts passed")
  }
}
