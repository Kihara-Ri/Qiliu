#if DEBUG
  import AVFoundation
  import Foundation

  extension Playback {
    // Bounded native-viewing check of the existing broadcaster-published
    // news channel; no external relay, recording, audio capture, or saved frames.
    func officialTVAudit(channel: Int) async {
      guard Source.tv.indices.contains(channel) else { return }
      let log = URL.documentsDirectory.appending(path: channel == 0 ? "official-cctv1-audit.txt" : "official-news-audit.txt")
      let source = Source.tv[channel]
      play(source, preferCompatibility: false)
      var previousItem: AVPlayerItem?
      var probe: VideoHealth?
      var startTime: Double?
      var lastTime: Double = 0
      var readySamples = 0
      var validContent = false
      var outcome = "UNVERIFIED"
      let until = Date().addingTimeInterval(80)
      while Date() < until {
        try? await Task.sleep(for: .milliseconds(400))
        if failed { outcome = "FAILED " + message; break }
        guard activeEngine == .native, let item = player.currentItem else { continue }
        if previousItem !== item {
          if let old = previousItem, let probe { old.remove(probe.output) }
          probe = VideoHealth()
          if let probe { item.add(probe.output) }
          previousItem = item
          startTime = nil
          readySamples = 0
          validContent = false
        }
        let now = item.currentTime()
        if var sample = probe, !sample.finished {
          if sample.looksCorrupted(now) || sample.persistentBlack {
            readySamples = 0
          }
          validContent = sample.validPicture
          probe = sample
        }
        if displayReady && lineDiagnostics.last?.observedFrame == true && now.seconds.isFinite {
          if startTime == nil { startTime = now.seconds }
          lastTime = now.seconds
          readySamples += 1
          if validContent && lastTime-(startTime ?? lastTime) >= 10 && readySamples >= 20 {
            outcome = "PASS"
            break
          }
        }
      }
      if let item = previousItem, let probe { item.remove(probe.output) }
      let rows = lineDiagnostics.map {
        "\($0.qualityLabel ?? "-") \($0.engineLabel ?? "-") \($0.result.title) decoded=\($0.observedFrame) display=\($0.displayReady) dimensions=\($0.dimensions ?? "-")"
      }
      let text = ([outcome, "\(source.title) local native audit displaySamples=\(readySamples) mediaSeconds=\(lastTime-(startTime ?? lastTime)) contentValidated=\(validContent)"] + rows + ["DONE"]).joined(separator: "\n")
      try? text.write(to: log, atomically: true, encoding: .utf8)
      endAuditSample()
    }

    // Opt-in integration run on the actual SwiftUI player's AVPlayer. Never save frames or media URLs.
    func audit() async {
      let log = URL.documentsDirectory.appending(path: "playback-audit.txt")
      var output = ""
      func record(_ text: String) {
        output += text + "\n"
        try? output.write(to: log, atomically: true, encoding: .utf8)
      }
      let args = ProcessInfo.processInfo.arguments
      let longRun = args.contains("-longRun")
      let samples = args.drop(while: { $0 != "-audit" }).dropFirst()
      for value in samples {
        record("START " + value)
        do {
          if value == "qr" {
            let (_, key, _) = try await BiliSession.generate()
            let result = try await BiliSession.poll(key)
            record(result.0)
            continue
          }
          let source: Source
          if value.hasPrefix("iptv:") {
            let directory = try await Directory.load()
            record(
              "IPTV \(directory.count) languages \(directory.filter{!($0.languages ?? []).isEmpty}.count)"
            )
            guard let match = directory.first(where: { $0.id == value }) else {
              throw Issue("频道不存在")
            }
            source = match
          } else {
            source = try Source.parse(value)
          }
          play(source)
          for step in 0...2 {
            var lastItem: AVPlayerItem?
            var tap: AVPlayerItemVideoOutput?
            var frames = 0
            var ticks = 0
            var begin = 0.0
            var last = 0.0
            var previousTime = Double.nan
            let until = Date().addingTimeInterval(step == 0 ? (longRun ? 100 : 44) : 24)
            while Date() < until {
              try await Task.sleep(for: .milliseconds(250))
              if failed {
                record("ERROR " + message)
                break
              }
              guard let item = player.currentItem else { continue }
              if lastItem !== item {
                if lastItem != nil { record("RECONNECT samples=\(frames) dt=\(last-begin)") }
                previousTime = .nan
                begin = 0
                last = 0
                frames = 0
                ticks = 0
                let port = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
                item.add(port)
                tap = port
                lastItem = item
                record(
                  "LINE \( (item.asset as? AVURLAsset)?.url.scheme ?? "-") \(index+1)/\(lines.count) quality \(selected) options \(options.map(\.label))"
                )
              }
              guard let tap else { continue }
              let time = item.currentTime()
              if tap.hasNewPixelBuffer(forItemTime: time),
                let pixel = tap.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
              {
                if frames == 0 { begin = time.seconds }
                if previousTime.isFinite && abs(time.seconds - previousTime) > 1.5 {
                  record("GAP \(time.seconds-previousTime)")
                }
                previousTime = time.seconds
                last = time.seconds
                frames += 1
                if frames == 1 {
                  record("FRAME \(CVPixelBufferGetWidth(pixel))x\(CVPixelBufferGetHeight(pixel))")
                }
                if last - begin >= (step == 0 ? (longRun ? 45 : 10) : 4) { break }
              }
              ticks += 1
              if ticks % 32 == 0 {
                record(
                  "WAIT clock=\(time.seconds) state=\(player.timeControlStatus.rawValue) samples=\(frames) status=\(item.status.rawValue) http=\(item.errorLog()?.events.last?.errorStatusCode ?? 0)"
                )
              }
            }
            record("RESULT \(step) samples=\(frames) dt=\(last-begin) \(details)")
            if let tap { lastItem?.remove(tap) }
            if frames < 2 || failed { break }
            if step == 0, let choice = options.last(where: { $0.id != selected }) {
              play(source, quality: choice.id)
            } else if (step == 0 || options.count > 1) && step < 2 && lines.count > 1 {
              play(source, start: (index + 1) % lines.count)
              if step == 0 { continue }
            } else {
              break
            }
          }
          endAuditSample()
        } catch { record("ERROR " + error.localizedDescription) }
      }
      record("DONE")
    }
  }
#endif
