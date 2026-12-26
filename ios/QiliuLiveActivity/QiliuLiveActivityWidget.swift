import ActivityKit
import SwiftUI
import WidgetKit

struct QiliuLiveAttributes: ActivityAttributes {
  public struct ContentState: Codable, Hashable {
    var title: String
    var platform: String
    var status: String
    var quality: String
    var isLive: Bool
    var isPaused: Bool
    var isTV: Bool
    var initial: String
    var accentIce: Bool
    var avatarData: Data?
  }

  var sourceID: String
}

@main
struct QiliuLiveActivityBundle: WidgetBundle {
  var body: some Widget {
    QiliuLiveActivityWidget()
  }
}

struct QiliuLiveActivityWidget: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: QiliuLiveAttributes.self) { context in
      let accent = accentColor(context.state.accentIce)
      HStack(spacing: 12) {
        emblem(state: context.state, accent: accent, size: 40)
        VStack(alignment: .leading, spacing: 3) {
          Text(context.state.title)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(QiliuPalette(ice: context.state.accentIce).ink)
            .lineLimit(1)
          HStack(spacing: 8) {
            statusPill(state: context.state, accent: accent)
            Text(context.state.platform)
              .font(.caption)
              .foregroundStyle(.secondary)
            if !context.state.quality.isEmpty {
              Text(context.state.quality)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.white.opacity(0.1), in: Capsule())
            }
          }
        }
        Spacer(minLength: 4)
        Image(systemName: context.state.isPaused ? "pause.fill" : "waveform")
          .font(.system(size: 16, weight: .semibold))
          .foregroundStyle(context.state.isPaused ? Color.secondary : accent)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 14)
      .activityBackgroundTint(QiliuPalette(ice: context.state.accentIce).ground)
      .activitySystemActionForegroundColor(accent)
    } dynamicIsland: { context in
      let accent = accentColor(context.state.accentIce)
      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          HStack(spacing: 8) {
            emblem(state: context.state, accent: accent, size: 34)
            Text(context.state.platform)
              .font(.caption.weight(.medium))
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
          .padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          HStack(spacing: 6) {
            if !context.state.quality.isEmpty {
              Text(context.state.quality)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.12), in: Capsule())
            }
            statusPill(state: context.state, accent: accent)
          }
          .padding(.trailing, 4)
        }
        DynamicIslandExpandedRegion(.bottom) {
          HStack {
            Text(context.state.title)
              .font(.system(size: 15, weight: .semibold))
              .foregroundStyle(.white)
              .lineLimit(1)
            Spacer(minLength: 8)
            Text("栖流")
              .font(.caption2.weight(.medium))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 6)
          .padding(.top, 4)
        }
      } compactLeading: {
        emblem(state: context.state, accent: accent, size: 22)
      } compactTrailing: {
        Image(systemName: context.state.isPaused ? "pause.fill" : (context.state.isLive ? "waveform" : "arrow.triangle.2.circlepath"))
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(context.state.isPaused ? Color.secondary : accent)
      } minimal: {
        emblem(state: context.state, accent: accent, size: 22)
      }
      .keylineTint(accent)
    }
  }

  /// 与 App 共用 Shared/QiliuTheme.swift 的配色。
  private func accentColor(_ ice: Bool) -> Color {
    QiliuPalette(ice: ice).accent
  }

  @ViewBuilder
  private func emblem(state: QiliuLiveAttributes.ContentState, accent: Color, size: CGFloat) -> some View {
    let corner: CGFloat = state.isTV ? size * 0.28 : size / 2
    ZStack {
      RoundedRectangle(cornerRadius: corner)
        .fill(accent.opacity(0.18))
      if let data = state.avatarData, let uiImage = UIImage(data: data) {
        Image(uiImage: uiImage)
          .resizable()
          .scaledToFill()
      } else if state.isTV {
        Image(systemName: "tv")
          .font(.system(size: size * 0.46, weight: .semibold))
          .foregroundStyle(accent)
      } else {
        Text(state.initial.isEmpty ? "栖" : state.initial)
          .font(.system(size: size * 0.44, weight: .bold))
          .foregroundStyle(accent)
      }
    }
    .frame(width: size, height: size)
    .clipShape(RoundedRectangle(cornerRadius: corner))
    .overlay(
      RoundedRectangle(cornerRadius: corner)
        .stroke(Color.white.opacity(0.18), lineWidth: 1)
    )
  }

  private func statusPill(state: QiliuLiveAttributes.ContentState, accent: Color) -> some View {
    HStack(spacing: 4) {
      Circle()
        .fill(state.isPaused ? Color.secondary : (state.isLive ? accent : Color.orange))
        .frame(width: 6, height: 6)
      Text(state.status)
        .font(.caption2.weight(.semibold))
        .foregroundStyle(state.isPaused ? Color.secondary : accent)
    }
    .padding(.horizontal, 7)
    .padding(.vertical, 3)
    .background((state.isPaused ? Color.white : accent).opacity(0.14), in: Capsule())
  }
}
