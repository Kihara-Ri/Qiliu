import Foundation

@main
struct TVDirectoryNavigationTests {
  static func main() throws {
    var count = 0
    func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
      precondition(condition(), label)
      count += 1
    }
    func source(_ id: String, _ name: String, _ country: String, aliases: [String] = []) -> Source {
      Source(title: name, id: id, lines: [URL(string: "https://example.invalid/test.m3u8")!],
        country: country, aliases: aliases)
    }
    let cctv = Source.tv[0]
    let dupe = source("iptv:CCTV1.cn", "CCTV 1 · CN", "CN")
    let jp = source("iptv:TVTokyo.jp", "TV Tokyo · JP", "JP", aliases: ["テレビ東京", "東京テレビ"])
    let news = source("iptv:TokyoNews.jp", "Tokyo News", "JP")
    let us = source("iptv:News.us", "World News", "US")
    let saved = source("iptv:Other.jp", "World News Plus", "JP")
    let tv = TVDirectoryCatalog.all([dupe, jp, news, us, saved], favorites: [], recent: [])
    expect(tv.filter { TVDirectoryCatalog.identity($0) == TVDirectoryCatalog.identity(cctv) }.count == 1, "Dedup CCTV across builtin and catalog")
    expect(TVDirectoryCatalog.all([dupe], favorites: [], recent: []).first(where: { TVDirectoryCatalog.identity($0) == TVDirectoryCatalog.identity(cctv) })?.id == dupe.id, "A real directory route outranks the scrambled broadcaster route")
    expect(TVDirectoryCatalog.featured([]).first == cctv && TVDirectoryCatalog.featured([dupe]).first?.lines == dupe.lines
      && TVDirectoryCatalog.featured([dupe]).first?.title == cctv.title, "Featured CCTV keeps its name and uses directory lines when there are some")
    expect(TVDirectoryCatalog.excluding([jp, news], shown: [jp]).map(\.id) == [news.id], "No nearby duplicated cards")
    expect(TVDirectoryCatalog.regions(tv, preferred: ["JP", "CN"]).first?.code == "JP", "Preferred locale ordering")
    expect(TVDirectoryCatalog.regions(tv, preferred: []).first(where: { $0.code == "JP" })?.count == 5, "Country count from unique entries including publisher feeds")
    expect(TVDirectoryCatalog.search("テレビ東京", sources: tv, favoriteIDs: [], recent: [], preferred: ["US"]).first?.id == jp.id, "Alias search across entire directory")
    expect(TVDirectoryCatalog.search("央视一套", sources: Source.tv, favoriteIDs: [], recent: [], preferred: ["JP"]).first?.id == cctv.id, "Chinese common alias")
    expect(TVDirectoryCatalog.search("World News", sources: tv, favoriteIDs: [TVDirectoryCatalog.identity(saved)], recent: [], preferred: ["JP"]).first?.id == us.id, "Exact name outranks favorite prefix")
    expect(TVDirectoryCatalog.search(" ", sources: tv, favoriteIDs: [], recent: [], preferred: []).isEmpty, "Blank query never displays global catalog")
    expect(TVQuickRegions.defaults(region: "JP", languages: ["zh-Hans"]).prefix(2) == ["JP", "CN"], "Locale-derived region/language and no duplicates")
    expect(TVQuickRegions.current(TVQuickRegions.encode(["US", "FR"])).count == 2, "Editable quick countries persist")
    expect(TVQuickRegions.current(TVQuickRegions.encode([])).isEmpty, "User can clear quick list")
    for alias in ["东京台", "テレ東", "东京电视台", "TV Tokyo"] {
      expect(TVDirectoryCatalog.nativeSearch(alias, sources: tv, favoriteIDs: [], recent: [], preferred: []).first?.id == jp.id, "TV Tokyo native alias")
    }

    let http = URL(string: "http://203.0.114.5:82/live/cctv1hd.m3u8")!
    expect(Directory.isPublicStream(http), "Directory accepts public http lines like the desktop app")
    for bad in ["http://192.168.1.2/a.m3u8", "http://127.0.0.1/a.m3u8", "http://10.0.0.1/a.m3u8", "http://172.20.0.1/a.m3u8",
      "http://nas.local/a.m3u8", "http://u:p@example.com/a.m3u8", "ftp://example.com/a.m3u8", "http://1.2.3/a.m3u8"] {
      expect(!Directory.isPublicStream(URL(string: bad)!), "Reject \(bad)")
    }
    expect(Directory.ordered([http, dupe.lines[0]]) == [dupe.lines[0], http], "Encrypted lines are tried first")
    var listed = dupe
    listed.lines = [http]
    let saved1 = TVDirectoryCatalog.enrich([cctv], using: [listed]).first!
    expect(saved1.id == cctv.id && saved1.lines == [http], "A saved broadcaster entry takes the directory's current lines")
    expect(TVAvailability.blocked(saved1) == nil && TVAvailability.blocked(cctv) != nil, "Another line unblocks the channel")
    expect(TVDirectoryCatalog.refreshed(jp, with: listed) == jp, "Never borrow another channel's lines")

    let publicSource = TVPublicSources.channels.first!
    let stale = source(publicSource.id, "Old mirror", "JP")
    expect(TVPublicSources.preferred(stale).lines == publicSource.lines, "Publisher source replaces unverified old routes")
    expect(TVPublicSources.preferred(jp) == jp, "Do not rewrite unrelated source")
    expect(TVPublicSources.preferred(dupe) == dupe, "Do not swap a saved CCTV route for the scrambled one")
    expect(TVDirectoryCatalog.all([], favorites: [], recent: []).contains(publicSource), "Publisher feeds available before directory load")
    expect(TVAuthorizedNews.search("朝日新闻").first?.videoID == "coYw-eVU0Ks", "Approved embed search")
    expect(TVAuthorizedNews.search("TVer").isEmpty && TVAuthorizedNews.search("ABEMA").isEmpty, "Unsupported platforms not advertised")
    expect(TVAuthorizedNews.referrer(bundleID: "io.example.Test") == "https://io.example.test", "Embed uses required app identity")
    let intl = source("iptv:CCTV4Asia.cn", "CCTV-4", "CN")
    expect(TVPublicSources.preferred(intl) == intl, "Preserve a real international media source; no web-only substitute")
    let cgtn = TVPublicSources.channels.first(where: { $0.id == "iptv:CGTN.cn" })!
    expect(cgtn.lines.count == 2 && cgtn.languages == ["eng"], "CGTN independent English channel with two publisher routes")
    expect(TVPublicSources.preferred(cgtn) == cgtn, "CGTN is not CCTV13")
    let noLine = Source(title: "TV Tokyo", id: "iptv:TVTokyo.jp", country: "JP")
    let webPage = Source(title: "TV Tokyo", id: "official.tv-tokyo", lines: [URL(string: "https://example.invalid/page")!], country: "JP")
    expect(TVDirectoryCatalog.nativeSearch("东京台", sources: [noLine, webPage], favoriteIDs: [], recent: [], preferred: []).isEmpty, "No web substitute for missing media")
    expect(TVDirectoryCatalog.nativeSearch("东京台", sources: [jp], favoriteIDs: [], recent: [], preferred: []).first?.lines == jp.lines, "Search preserves native playback routes")

    let u = URL(string: "https://example.invalid/private?sig=secret")!
    let custom = TVCustomSources.entry(name: "My TV", url: u, country: "JP", categories: "Music")!
    expect(custom.id.hasPrefix("customTV:") && !custom.id.contains("secret"), "Opaque stable source identity")
    expect(TVDirectoryCatalog.isTV(custom), "Custom source is explicit TV")
    let edited = TVCustomSources.entry(name: "New name", url: u, country: "CN", categories: "", existingID: custom.id)!
    expect(edited.id == custom.id && edited.title == "New name", "Edit preserves source identity")
    expect(TVCustomSources.validatedURL("http://example.invalid/stream") == nil, "Only HTTPS accepted")
    expect(TVCustomSources.validatedURL("https://user:pass@example.invalid/stream") == nil, "Credentials in authority rejected")
    let duplicated = TVCustomSources.entry(name: "Copy", url: u, country: "", categories: "")!
    expect(TVCustomSources.duplicate(duplicated, in: [custom]), "Reject duplicate URL")
    let fixture = """
    #EXTM3U
    #EXTINF:-1 group-title="World, News",Imported
    https://example.invalid/live.m3u8
    #EXTINF:-1,Duplicate
    https://example.invalid/live.m3u8
    #EXTINF:-1,Insecure
    http://example.invalid/live.m3u8
    """
    let imported = try TVCustomSources.parseM3U(Data(fixture.utf8), existing: [custom], defaultCountry: "JP")
    expect(imported.sources.count == 1 && imported.duplicates == 1 && imported.rejected == 1, "M3U parsing, dedup and rejection")
    expect(imported.sources[0].country == "JP", "Regional import uses selected country")
    expect(imported.sources[0].title == "Imported" && imported.sources[0].categories == ["World, News"], "Quoted group-title retained")
    expect((try? TVCustomSources.parseM3U(Data("#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4,\nhttps://example.invalid/segment.ts".utf8), existing: [])) == nil, "Reject HLS segment playlist")
    expect((try? TVCustomSources.parseM3U(Data(repeating: 0, count: 1_000_001), existing: [])) == nil, "Bounded input size")

    let suite = "QiliuTVDirectoryTest." + UUID().uuidString
    let store = UserDefaults(suiteName: suite)!
    defer { store.removePersistentDomain(forName: suite) }
    let arbitrary = Source(title: "Media", id: "https://example.invalid/movie.mp4", lines: [u])
    TVViewingHistory.record(arbitrary, store: store)
    expect(TVViewingHistory.read(store: store).isEmpty, "Generic media omitted from TV history")
    TVViewingHistory.record(cctv, store: store)
    TVViewingHistory.record(dupe, store: store)
    TVViewingHistory.record(custom, store: store)
    expect(TVViewingHistory.read(store: store).map(\.id) == [dupe.id], "Deleted or unsaved custom source stays out of history")
    TVCustomSources.save([custom], store: store)
    TVViewingHistory.record(custom, store: store)
    expect(TVViewingHistory.read(store: store).map(\.id) == [custom.id, dupe.id], "Recent history dedup and current ordering")
    expect(TVViewingHistory.hasPlayed(custom, in: TVViewingHistory.read(store: store)), "Confirmed exact source")
    var changedRoute = custom
    changedRoute.lines = [URL(string: "https://example.invalid/changed.m3u8")!]
    expect(!TVViewingHistory.hasPlayed(changedRoute, in: TVViewingHistory.read(store: store)), "Changed route needs fresh evidence")
    TVViewingHistory.remove(custom, store: store)
    expect(TVViewingHistory.read(store: store).map(\.id) == [dupe.id], "Deletion clears only custom recent entry")
    TVCustomSources.save([edited], store: store)
    expect(TVCustomSources.read(store: store).first == edited, "Independent custom source storage")
    expect(TVCustomSources.resolve(custom, store: store) == edited, "Resume resolves edited source")
    TVCustomSources.save([], store: store)
    expect(TVCustomSources.resolve(custom, store: store) == nil, "Resume cannot revive deleted custom source")
    print("\(count) TV directory, custom source and history contracts passed")
  }
}
