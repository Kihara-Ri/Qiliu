import Foundation
@main
struct CCTVPlaybackPolicyTests {
  static func main() {
    let master = URL(string: "https://ldncctvwbcdtxy.liveplay.myqcloud.com/ldncctvwbcd/cdrmldcctv1_1/index.m3u8")!
    let fixture = """
    #EXTM3U
    #EXT-X-STREAM-INF:BANDWIDTH=3200000,RESOLUTION=1920x1080
    /ldncctvwbcd/high.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=1800000,RESOLUTION=1280x720
    medium.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=854x480
    /ldncctvwbcd/low.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=64000,CODECS="mp4a.40.2"
    audio.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=600000,RESOLUTION=640x360
    https://untrusted.example/other.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=600000,RESOLUTION=640x360
    /ldncctvwbcd/low.ts
    """
    let variants = CCTVPlaybackPolicy.variants(fixture, master: master)
    precondition(variants.map(\.height) == [1080,720,480])
    precondition(CCTVPlaybackPolicy.order(variants, requested: "").map(\.height) == [720,480,1080])
    precondition(CCTVPlaybackPolicy.order(variants, requested: "cctv-1080").map(\.height) == [1080,720,480])
    precondition(CCTVPlaybackPolicy.order(variants, requested: "cctv-480").map(\.height) == [480,720,1080])
    precondition(CCTVPlaybackPolicy.variants("#EXTM3U\n#EXTINF:2,\n1.ts", master: master).isEmpty)
    precondition(CCTVPlaybackPolicy.variants(fixture, master: URL(string: "https://other.example/index.m3u8")!).isEmpty)
    var evidence = VideoStartupEvidence()
    for _ in 0..<40 { evidence.observe(frame: false, advancing: false, interval: 0.4) }
    precondition(!evidence.ready && !evidence.missingVideo)
    for _ in 0..<20 { evidence.observe(frame: false, advancing: true, interval: 0.4) }
    precondition(!evidence.ready && !evidence.missingVideo)
    for _ in 0..<12 { evidence.observe(frame: false, advancing: true, interval: 0.4) }
    precondition(!evidence.ready && evidence.missingVideo)
    evidence.observe(frame: true, advancing: true, interval: 0.4)
    precondition(evidence.ready && !evidence.missingVideo)
    print("10 CCTV variant and video-startup contracts passed")
  }
}
