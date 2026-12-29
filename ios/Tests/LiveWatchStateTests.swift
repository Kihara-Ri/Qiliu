import Foundation

/// Synthetic state and parser contract tests, no platform APIs or media accessed.
/// Run from repository root:
/// swiftc ios/Qiliu/Model/LiveWatchState.swift ios/Tests/LiveWatchStateTests.swift -o /tmp/qiliu-live-state-tests && /tmp/qiliu-live-state-tests
@main
struct LiveWatchStateTests {
  static func main() throws {
    var count = 0
    func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
      precondition(condition(), message)
      count += 1
    }

    var state = LiveWatchState()
    expect(!state.observe(.live, for: "alice"), "First live observation is baseline, not an event")
    expect(!state.observe(.live, for: "alice"), "Continuing live session should not repeat")
    expect(!state.observe(.unknown, for: "alice"), "Unknown must not notify")
    expect(!state.observe(.live, for: "alice"), "Unknown must not cause fake offline→live")
    expect(!state.observe(.offline, for: "alice"), "Offline is not a live event")
    expect(!state.observe(.unknown, for: "alice"), "Unknown preserves offline baseline")
    expect(state.observe(.live, for: "alice"), "Authoritative offline→live triggers once")
    expect(!state.observe(.live, for: "alice"), "Dedup within live session")

    expect(!state.observe(.offline, for: "bob"), "Second room independent baseline")
    expect(!state.observe(.live, for: "alice"), "Second room cannot reset first room")
    expect(state.observe(.live, for: "bob"), "Second room transition independent")
    let encoded = try JSONEncoder().encode(state)
    state = try JSONDecoder().decode(LiveWatchState.self, from: encoded)
    expect(!state.observe(.live, for: "bob"), "Dedup survives process restart")
    expect(!state.observe(.offline, for: "bob"), "Offline permits future live event")
    expect(state.observe(.live, for: "bob"), "Next live session may notify")

    state.forget("bob")
    expect(!state.observe(.live, for: "bob"), "Re-subscription silently takes a new baseline")
    state.retainOnly(["alice"])
    expect(state.known["bob"] == nil, "No stale state remains for disabled rooms")
    expect(!state.observe(.unknown, for: "charlie"), "Unknown first observation is not a baseline")
    expect(state.known["charlie"] == nil, "Unknown room is not considered offline")
    expect(!state.observe(.live, for: "charlie"), "Unknown→live without offline confirmation is silent")

    expect(LiveObservation.huya("ON") == .live, "Huya live status")
    expect(LiveObservation.huya("OFF") == .offline, "Huya offline status")
    expect(LiveObservation.huya("REPLAY") == .offline, "Huya replay is not live")
    expect(LiveObservation.huya("") == .unknown, "Huya missing status remains unknown")
    expect(LiveObservation.bili("1") == .live, "Bilibili live status")
    expect(LiveObservation.bili("2") == .offline, "Bilibili replay is not live")
    expect(LiveObservation.bili("0") == .offline, "Bilibili offline")
    expect(LiveObservation.bili("9") == .unknown, "Unexpected Bilibili value")
    expect(LiveObservation.douyu("1", replay: "0") == .live, "Douyu live status")
    expect(LiveObservation.douyu("1", replay: "1") == .offline, "Douyu replay is not live")
    expect(LiveObservation.douyu("1", replay: "") == .unknown, "Ambiguous Douyu live/replay")
    expect(LiveObservation.douyu("2", replay: "") == .offline, "Douyu explicit offline")
    expect(LiveObservation.douyu("99", replay: "0") == .unknown, "Unexpected Douyu status")
    expect(LiveObservation.douyin("2") == .live, "Douyin live")
    expect(LiveObservation.douyin("4") == .offline, "Douyin offline")
    expect(LiveObservation.douyin("") == .unknown, "Missing Douyin status")
    expect(LiveObservation.twitch(channel: "alice", stream: NSNull()) == .offline, "Twitch explicit null stream")
    expect(LiveObservation.twitch(channel: "alice", stream: ["id": "1"]) == .live, "Twitch live")
    expect(LiveObservation.twitch(channel: "", stream: ["id": "1"]) == .unknown, "Twitch unknown user")
    expect(LiveObservation.twitch(channel: "alice", stream: nil) == .unknown, "Twitch missing field")
    expect(LiveObservation.twitch(channel: "alice", stream: [:] as [String: Any]) == .unknown, "Twitch malformed object")
    print("\(count) passed")
  }
}
