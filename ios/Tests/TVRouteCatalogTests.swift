import Foundation

@main struct TVRouteCatalogTests {
  static func main() throws {
    var count = 0
    func expect(_ result: Bool, _ message: String) {
      precondition(result, message); count += 1
    }
    let now = Date(timeIntervalSince1970: 1000)
    let a = TVManagedRoute(id: "a", channel: "CCTV1.cn", provider: "央视", url: URL(string:"https://a.example/main.m3u8")!)
    let b = TVManagedRoute(id: "b", channel: "CCTV1.cn", provider: "澳广视", url: URL(string:"https://b.example/main.m3u8")!)
    let c = TVManagedRoute(id: "c", channel: "CCTV13.cn", provider: "来源", url: URL(string:"https://c.example/main.m3u8")!)
    let bytes = try JSONEncoder().encode(TVRouteCatalog(version: 1, routes:[a,b,c,a]))
    let decoded = try TVRouteCatalog.decode(bytes)
    expect(decoded.routes.count == 3, "deduplicate catalog")
    expect(decoded.forChannel("CCTV1.cn") == [a,b], "exact channel")
    expect(decoded.forChannel("CCTV13.cn") == [c], "never confuse CCTV1 with 13")
    let invalid = TVManagedRoute(id:"http",channel:"CCTV1.cn",provider:"bad",url:URL(string:"http://a.example/x.m3u8")!)
    let sensitive = TVManagedRoute(id:"secret",channel:"CCTV1.cn",provider:"bad",url:URL(string:"https://a.example/x.m3u8?token=secret")!)
    let notManifest = TVManagedRoute(id:"segment",channel:"CCTV1.cn",provider:"bad",url:URL(string:"https://a.example/x.ts")!)
    let invalidBytes = try JSONEncoder().encode(TVRouteCatalog(version:1,routes:[a,invalid,sensitive,notManifest]))
    expect(try TVRouteCatalog.decode(invalidBytes).routes == [a], "reject non-manifest, credentials")
    expect((try? TVRouteCatalog.decode(JSONEncoder().encode(TVRouteCatalog(version:2,routes:[a])))) == nil, "unknown schema rejected")
    let x = TVRouteAttempt(id:"a-720",providerID:"a",label:"720p",url:a.url)
    let y = TVRouteAttempt(id:"a-576",providerID:"a",label:"576p",url:URL(string:"https://a.example/576.m3u8")!)
    let z = TVRouteAttempt(id:"b-auto",providerID:"b",label:"澳广视 · 自动",url:b.url)
    expect(TVRouteOrdering.order([x,y,z], requested:"", observations:[:], now:now) == [x,z,y], "independent provider before next quality")
    let bad = TVRouteObservation(state:.failed, date:now)
    let good = TVRouteObservation(state:.picture, date:now)
    expect(TVRouteOrdering.order([x,y,z], requested:"", observations:[x.url:bad,z.url:good], now:now).first == z, "actual picture outranks failed")
    expect(TVRouteOrdering.order([x,y,z], requested:x.id, observations:[x.url:bad,z.url:good], now:now).first == x, "explicit choice first")
    expect(TVRouteOrdering.order([x,y,z], requested:"", observations:[x.url:bad,z.url:good], now:now.addingTimeInterval(7200)).first == x, "stale network observations expire")
    expect(TVRouteOrdering.eligible(.http(403)) == false, "denial not usable")
    expect(TVRouteOrdering.eligible(.manifestReachable("声明 AES-128 加密")) == false, "unknown protection not promoted")
    expect(TVRouteOrdering.eligible(.manifestReachable("HTTP 200；主清单")) == true, "manifest candidate only")
    print("PASS \(count) route catalog tests")
  }
}
