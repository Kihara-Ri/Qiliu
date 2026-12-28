/// 收藏的分组，规则与桌面 `src/ui/sources.ts` 的 `groupOf` 一致。
enum FavoriteGroup: Equatable {
  case live, unknown, offline

  /// 电视频道和正在顺利播放的收藏算作「现在能看」，已知放不了的电视频道归到最后；其余看最近一次查询的开播状态。
  @MainActor
  static func of(_ source: Source, in model: Playback) -> FavoriteGroup {
    if source.id == model.current?.id, model.message.isEmpty, !model.failed { return .live }
    if source.isTelevision { return model.unavailability(source) == nil ? .live : .offline }
    switch model.statuses[source.id] ?? "" {
    case "直播中", "回放": return .live
    case "未开播": return .offline
    default: return .unknown
    }
  }
}
