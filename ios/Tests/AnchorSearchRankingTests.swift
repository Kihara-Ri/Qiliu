import Foundation

@main
struct AnchorSearchRankingTests {
  struct Hit: Equatable {
    let id: String
    let title: String
    let site: String
    let live: Bool
  }
  static func main() {
    let sample = [
      Hit(id: "huya-fuzzy1", title: "拉风龙精彩集锦", site: "虎牙", live: true),
      Hit(id: "huya-fuzzy2", title: "风起-彩虹", site: "虎牙", live: true),
      Hit(id: "huya-prefix", title: "风彩小屋", site: "虎牙", live: true),
      Hit(id: "huya-exact", title: "风彩", site: "虎牙", live: false),
      Hit(id: "bili-prefix", title: "风彩丶", site: "Bilibili", live: true),
      Hit(id: "bili-prefix2", title: "风彩夜华", site: "Bilibili", live: true),
      Hit(id: "bili-contains", title: "游戏玩家展风彩", site: "Bilibili", live: false),
      Hit(id: "douyu-prefix", title: "风彩锅丶", site: "斗鱼", live: true),
      Hit(id: "huya-prefix2", title: "风彩虎牙", site: "虎牙", live: true),
      Hit(id: "bili-prefix", title: "风彩丶", site: "Bilibili", live: true)
    ]
    func rank(_ items: [Hit], _ query: String) -> [String] {
      AnchorSearchRanking.rank(items, query: query, id: { $0.id },
        name: { $0.title }, platform: { $0.site }, live: { $0.live }).map(\.id)
    }
    let ranked = rank(sample, "风彩")
    precondition(ranked == ["huya-exact", "bili-prefix", "huya-prefix", "douyu-prefix",
      "bili-prefix2", "huya-prefix2", "bili-contains", "huya-fuzzy1", "huya-fuzzy2"],
      "Exact/prefix/contains, cross-platform fairness, offline relevance and dedup")
    precondition(rank([Hit(id: "exact", title: "ＡＢＣ", site: "斗鱼", live: false),
      Hit(id: "similar", title: "Xabc", site: "虎牙", live: true)], "abc") == ["exact", "similar"])
    precondition(rank(sample, " ").isEmpty)
    print("3 ranking contract cases passed")
  }
}
