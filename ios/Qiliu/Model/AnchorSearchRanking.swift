import Foundation

/// Match quality outranks live state. Within the same match/live tier, interleave
/// providers in stable round-robin order instead of letting a provider's full page
/// crowd out equally relevant hits from another platform.
enum AnchorSearchRanking {
  static func rank<T>(_ items: [T], query: String, id: (T) -> String,
    name: (T) -> String, platform: (T) -> String, live: (T) -> Bool) -> [T] {
    let needle = normalize(query)
    guard !needle.isEmpty else { return [] }
    var seen = Set<String>()
    let unique = items.filter { seen.insert(id($0)).inserted }
    func match(_ item: T) -> Int {
      let title = normalize(name(item))
      if title == needle { return 0 }
      if title.hasPrefix(needle) { return 1 }
      if title.contains(needle) { return 2 }
      return 3
    }
    let preferred = ["Bilibili", "虎牙", "斗鱼"]
    let platforms = preferred + Set(unique.map(platform)).subtracting(preferred).sorted()
    var ranked = [T]()
    for relevance in 0...3 {
      for isLive in [true, false] {
        let tier = unique.filter { match($0) == relevance && live($0) == isLive }
        let groups = platforms.map { site in tier.filter { platform($0) == site } }
        for index in 0..<(groups.map(\.count).max() ?? 0) {
          for group in groups where group.indices.contains(index) { ranked.append(group[index]) }
        }
      }
    }
    return ranked
  }

  private static func normalize(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
      .folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: nil)
  }
}
