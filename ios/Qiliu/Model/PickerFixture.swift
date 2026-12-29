#if DEBUG
  import Foundation

  /// 选台页的离线演示数据（启动参数 `-uiTest -pickerFixture`），界面测试和改版截图共用。
  /// 主播与节目都是虚构或合成的，不访问直播间；画面来自可选的 Documents/fixture.mp4。
  enum PickerFixture {
    static var enabled: Bool {
      let args = ProcessInfo.processInfo.arguments
      return args.contains("-uiTest") && args.contains("-pickerFixture")
    }

    static let streamers = [
      Source(title: "阿梨", id: "https://www.huya.com/10000000001"),
      Source(title: "北川", id: "https://live.bilibili.com/10000000002"),
      Source(title: "小满", id: "https://www.douyu.com/10000000003"),
      Source(title: "青柠", id: "https://www.huya.com/10000000004"),
      Source(title: "老周", id: "https://live.bilibili.com/10000000005"),
    ]

    static let statuses = [
      streamers[0].id: "直播中", streamers[1].id: "直播中", streamers[2].id: "直播中",
      streamers[3].id: "未开播", streamers[4].id: "未开播",
    ]

    static var channels: [Source] {
      func item(_ id: String, _ title: String, _ country: String) -> Source {
        Source(title: title, id: "iptv:" + id,
          lines: [URL(string: "https://example.invalid/fixture.m3u8")!],
          country: country, categories: ["general"], languages: [country == "JP" ? "jpn" : "zho"])
      }
      return [
        item("NHKWorldJapan.jp", "NHK World", "JP"),
        item("TVTokyo.jp", "TV Tokyo", "JP"),
        item("Weathernews.jp", "Weathernews", "JP"),
        item("TokyoMX1.jp", "TOKYO MX1", "JP"),
        item("CGTN.cn", "CGTN", "CN"),
        item("CGTNDocumentary.cn", "CGTN 纪录", "CN"),
      ]
    }

    static var seenChannel: Source { channels[4] }
    static var unavailable: [String: TVAvailability.Record] {
      let failures: [(Source, PlaybackDiagnosis)] = [(channels[1], .http(404)), (channels[3], .timeout)]
      return Dictionary(uniqueKeysWithValues: failures.map { source, result in
        (TVDirectoryCatalog.identity(source), .init(reason: TVAvailability.reason(for: result)!, lines: source.lines, date: Date(), fromProbe: false))
      })
    }
    static var video: URL? {
      let url = URL.documentsDirectory.appending(path: "fixture.mp4")
      return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }
  }
#endif
