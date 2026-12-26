import SwiftUI

struct PlaybackDiagnosticsSheet: View {
  @EnvironmentObject var model: Playback
  @Environment(\.qiliuPalette) var palette
  @Environment(\.dismiss) var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          if let diagnostic = model.resolutionDiagnostic {
            diagnosis(diagnostic)
          }
          if model.lineDiagnostics.isEmpty {
            Text("尚无播放器线路记录。").foregroundStyle(palette.muted)
          } else {
            ForEach(Array(model.lineDiagnostics.reversed())) { report in
              reportRow(report)
            }
          }
        } header: {
          Text("实际播放记录")
        } footer: {
          Text("这里只展示播放器实际观察到的状态。播放时钟推进不等于视频已解码，且一次成功不能保证持续可播。")
        }

        Section {
          Button {
            model.inspectManifests()
          } label: {
            HStack {
              if model.probingManifests { ProgressView().controlSize(.small) }
              else { Image(systemName: "waveform.path.ecg") }
              Text(model.probingManifests ? "正在检查清单…" : "检查线路清单")
              Spacer()
            }
          }
          .disabled(model.probingManifests || (model.lines.isEmpty && (model.current?.lines.isEmpty ?? true)))
          .accessibilityIdentifier("probeManifests")

          ForEach(model.manifestDiagnostics) { report in reportRow(report) }
        } header: {
          Text("只检查 HLS 清单")
        } footer: {
          Text("最多检查前 5 条 HTTPS .m3u8 清单，不下载媒体分片、不获取密钥或 DRM 许可证。清单可读不等于可播放。403 不足以证明地区限制。")
        }
      }
      .scrollContentBackground(.hidden)
      .background(palette.ground)
      .navigationTitle("线路诊断")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
      }
    }
    .tint(palette.accent)
  }

  private func reportRow(_ report: LineDiagnosis) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(report.qualityLabel.map { "画质 " + $0 } ?? "线路 \(report.line)").font(.caption.weight(.semibold))
        if let engine = report.engineLabel { Text(engine).font(.caption2) }
        Spacer()
        Text(report.host).font(.caption2).lineLimit(1).truncationMode(.middle)
      }
      .foregroundStyle(palette.muted)
      diagnosis(report.result)
      if let size = report.dimensions { Text("解码尺寸："+size).font(.caption).foregroundStyle(palette.muted) }
      if report.observedFrame { Text(report.displayReady ? "显示层曾准备好" : "解码后尚未观察到显示层就绪").font(.caption).foregroundStyle(palette.muted) }
      if report.observedFrame && report.result != .videoDecoded {
        Label("本次连接曾实际解码视频帧", systemImage: "checkmark.circle")
          .font(.caption)
          .foregroundStyle(palette.live)
      }
    }
    .padding(.vertical, 3)
  }

  private func diagnosis(_ result: PlaybackDiagnosis) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Label(result.title, systemImage: result.isPositive ? "checkmark.circle" : "info.circle")
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(result.isPositive ? palette.live : palette.ink)
      Text(result.detail).font(.caption).foregroundStyle(palette.muted)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}
