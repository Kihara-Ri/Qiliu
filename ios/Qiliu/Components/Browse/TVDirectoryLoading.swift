import SwiftUI

struct TVDirectoryLoading: ViewModifier {
  @EnvironmentObject private var model: Playback
  @Binding var channels: [Source]
  @Binding var error: String
  let attempt: Int

  func body(content: Content) -> some View {
    content.task(id: attempt) {
      guard channels.isEmpty else { return }
      error = ""
      do {
        let data = try await TVDirectoryLoader.shared.load()
        guard !Task.isCancelled else { return }
        channels = data
        model.adoptDirectory(data)
        #if DEBUG
          if ProcessInfo.processInfo.arguments.contains("-tvNavigationFixture") ||
            ProcessInfo.processInfo.arguments.contains("-tvDiagnosticsFixture") { return }
        #endif
        // Optional metadata does not block display of directory or search.
        let logos = await ChannelLogoIndex.shared.logos()
        if !Task.isCancelled && !logos.isEmpty {
          channels = channels.map { source in
            var enriched = source
            if let id = ChannelLogoSelection.catalogID(source.id) {
              enriched.avatar = logos[id] ?? source.avatar
            }
            return enriched
          }
        }
      } catch {
        if !Task.isCancelled { self.error = error.localizedDescription }
      }
    }
  }
}
