// Only included in the standalone model test command, never in the iOS app.
// The synthetic tests don't access Bilibili credentials or a network endpoint.
enum BiliSession {
  static func cookie() -> String? { nil }
}
