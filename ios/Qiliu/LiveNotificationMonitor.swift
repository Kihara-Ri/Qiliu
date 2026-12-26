import BackgroundTasks
import SwiftUI
import UserNotifications

/// A local, per-room opt-in. Subscriptions are deliberately separate from bookmarks.
@MainActor
final class LiveNotificationMonitor: ObservableObject {
  static let shared = LiveNotificationMonitor()
  static let refreshID = "io.github.kiharari.Qiliu.live-refresh"
  private static let notificationPrefix = "qiliu.live."
  private let store: UserDefaults
  private let center = UNUserNotificationCenter.current()
  private let isUITest = ProcessInfo.processInfo.arguments.contains("-uiTest")
  @Published private(set) var enabled: Bool
  @Published private(set) var subscriptions: [Source]
  @Published private(set) var permission: UNAuthorizationStatus = .notDetermined
  @Published private(set) var bannersAllowed = false
  @Published private(set) var backgroundAvailable = false
  @Published private(set) var revision = 0
  @Published private(set) var pendingRoom: String?
  private var state: LiveWatchState
  private var polling = false
  private var requestingPermission = false
  private var registered = false
  private var cursor: Int
  @Published private(set) var remotePaired = false
  @Published private(set) var remoteReady = false
  @Published private(set) var remoteSyncedCount: Int?
  @Published private(set) var remoteSyncing = false
  @Published private(set) var remoteError: String?
  private var remoteCredential: RemoteLiveAlerts.Credential?
  var deliveryAuthorized: Bool { remotePaired ? remoteReady : authorized }
  var remoteURL: URL? { remoteCredential?.baseURL }
  var remoteDefaultURL: String { remoteURL?.absoluteString ?? RemoteLiveAlerts.defaultURL }


  private init() {
    let testing = ProcessInfo.processInfo.arguments.contains("-uiTest")
    let defaults = testing
      ? UserDefaults(suiteName: "QiliuLiveNotificationUITests")! : UserDefaults.standard
    if testing { defaults.removePersistentDomain(forName: "QiliuLiveNotificationUITests") }
    store = defaults
    enabled = store.object(forKey: "liveAlerts.enabled") as? Bool ?? true
    subscriptions = store.data(forKey: "liveAlerts.subscriptions")
      .flatMap { try? JSONDecoder().decode([Source].self, from: $0) } ?? []
    state = store.data(forKey: "liveAlerts.state")
      .flatMap { try? JSONDecoder().decode(LiveWatchState.self, from: $0) } ?? LiveWatchState()
    cursor = max(0, store.integer(forKey: "liveAlerts.cursor"))
    state.retainOnly(Set(subscriptions.map(\.id)))
    if !testing {
      remoteCredential = RemoteLiveAlerts.read()
      remotePaired = remoteCredential != nil
    }
  }

  var configured: Bool { enabled && !subscriptions.isEmpty }
  var authorized: Bool {
    permission == .authorized || permission == .provisional || permission == .ephemeral
  }

  static func supports(_ source: Source) -> Bool {
    guard !source.isTelevision, let host = URL(string: source.id)?.host else { return false }
    return ["www.huya.com", "live.bilibili.com", "www.douyu.com", "www.twitch.tv",
      "live.douyin.com", "v.douyin.com"].contains(host)
  }

  func isSubscribed(_ id: String) -> Bool {
    subscriptions.contains { $0.id == id }
  }

  func setEnabled(_ value: Bool) {
    guard enabled != value else { return }
    enabled = value
    store.set(value, forKey: "liveAlerts.enabled")
    // Turning alerts off and on must not replay events that occurred while off.
    state = LiveWatchState()
    persistState()
    revision += 1
    if !value {
      cancelPending(subscriptions.map(\.id))
      if !isUITest { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID) }
    } else if configured && !remotePaired {
      Task { await requestPermissionIfNeeded() }
    }
    if remotePaired { Task { await syncRemote() } }
  }

  func toggle(_ source: Source) {
    guard Self.supports(source) else { return }
    if let index = subscriptions.firstIndex(where: { $0.id == source.id }) {
      subscriptions.remove(at: index)
      cancelPending([source.id])
    } else {
      subscriptions.append(source)
    }
    state.forget(source.id)
    persistState()
    persistSubscriptions()
    revision += 1
    if remotePaired {
      Task { await syncRemote() }
    } else if configured {
      Task { await requestPermissionIfNeeded() }
    } else if !isUITest {
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
    }
  }

  func refreshAuthorization() async {
    if isUITest {
      permission = .authorized
      bannersAllowed = true
      backgroundAvailable = false
      return
    }
    let settings = await center.notificationSettings()
    permission = settings.authorizationStatus
    bannersAllowed = settings.alertSetting == .enabled
    backgroundAvailable = UIApplication.shared.backgroundRefreshStatus == .available
    if !authorized {
      // If system permission is withdrawn, take fresh baselines on reauthorization.
      state = LiveWatchState()
      persistState()
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
    }
  }

  func requestPermissionIfNeeded() async {
    guard !remotePaired, !requestingPermission, configured else { return }
    requestingPermission = true
    defer { requestingPermission = false }
    await refreshAuthorization()
    if !isUITest && permission == .notDetermined && configured {
      _ = try? await center.requestAuthorization(options: [.alert, .sound])
      await refreshAuthorization()
    }
    if configured && authorized { scheduleBackground() }
    revision += 1
  }

  private func persistState() {
    store.set(try? JSONEncoder().encode(state), forKey: "liveAlerts.state")
  }

  private func persistSubscriptions() {
    store.set(try? JSONEncoder().encode(subscriptions), forKey: "liveAlerts.subscriptions")
  }

  private func cancelPending(_ ids: [String]) {
    guard !isUITest else { return }
    center.removePendingNotificationRequests(withIdentifiers: ids.map { Self.notificationPrefix + $0 })
  }

  /// One bounded batch at a time, no media playback or HLS downloads.
  /// Persist progress after each room so background expiration cannot discard an entire scan.
  @discardableResult
  func poll(background: Bool = false) async -> Bool {
    guard !isUITest, !remotePaired, configured, !polling, !Task.isCancelled else { return false }
    polling = true
    defer { polling = false }
    await refreshAuthorization()
    guard configured, authorized, !Task.isCancelled else { return false }
    let epoch = revision
    let snapshot = subscriptions
    let start = cursor % snapshot.count
    let ordered = Array(snapshot[start...]) + Array(snapshot[..<start])
    // iOS only provides a short background execution window. Rotate through
    // a large subscription list over successive wakes rather than starving its tail.
    let limit = background ? min(4, ordered.count) : ordered.count
    let selected = Array(ordered.prefix(limit))
    var completed = 0
    for offset in stride(from: 0, to: selected.count, by: 4) {
      guard !Task.isCancelled, revision == epoch, configured, authorized else { return false }
      let batch = Array(selected[offset..<min(offset+4, selected.count)])
      await withTaskGroup(of: (Source, Plan?).self) { group in
        for source in batch {
          group.addTask { (source, try? await Resolver.resolve(source, metadata: true)) }
        }
        for await (source, plan) in group {
          guard !Task.isCancelled, revision == epoch, configured, authorized,
            isSubscribed(source.id) else { group.cancelAll(); continue }
          await accept(source, plan, epoch: epoch)
          completed += 1
        }
      }
      if !Task.isCancelled && revision == epoch {
        // All requests in the bounded batch were attempted, even failures.
        cursor = (start + offset + batch.count) % snapshot.count
        store.set(cursor, forKey: "liveAlerts.cursor")
      }
    }
    return !Task.isCancelled && revision == epoch && completed == selected.count
  }

  private func accept(_ source: Source, _ plan: Plan?, epoch: Int) async {
    guard !remotePaired, let plan, !Task.isCancelled, revision == epoch else { return }
    if let index = subscriptions.firstIndex(where: { $0.id == source.id }),
      plan.source != subscriptions[index], Self.supports(plan.source) {
      subscriptions[index] = plan.source
      persistSubscriptions()
    }
    let observation = plan.live.map { $0 ? LiveObservation.live : .offline } ?? .unknown
    let notify = state.observe(observation, for: source.id)
    persistState()
    guard notify, revision == epoch, configured, isSubscribed(source.id) else { return }
    if Task.isCancelled {
      _ = state.observe(.offline, for: source.id)
      persistState()
      return
    }
    let content = UNMutableNotificationContent()
    content.title = "\(plan.source.displayTitle) 开播了"
    content.body = "\(source.platformName)  点按打开直播间"
    content.sound = .default
    content.threadIdentifier = "qiliu.live"
    content.userInfo = ["qiliuLiveRoom": source.id]
    let identifier = Self.notificationPrefix + source.id
    do {
      try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    } catch {
      // A failed enqueue can be retried on the next live observation, but never
      // restore an unsubscribed room or a previous notification configuration.
      if revision == epoch && isSubscribed(source.id) {
        _ = state.observe(.offline, for: source.id)
        persistState()
      }
    }
  }

  func registerBackground() {
    guard !isUITest, !registered else { return }
    registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshID, using: nil) { task in
      guard let refresh = task as? BGAppRefreshTask else {
        task.setTaskCompleted(success: false)
        return
      }
      Task { @MainActor in
        self.scheduleBackground()
        let operation = Task { @MainActor in await self.poll(background: true) }
        refresh.expirationHandler = { operation.cancel() }
        let success = await operation.value
        refresh.setTaskCompleted(success: success)
      }
    }
  }

  func scheduleBackground() {
    guard !isUITest, !remotePaired, registered, configured, permission != .denied,
      UIApplication.shared.backgroundRefreshStatus == .available else { return }
    // earliestBeginDate is a lower bound, not a timer or promised interval.
    let request = BGAppRefreshTaskRequest(identifier: Self.refreshID)
    request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)
    // A new request replaces the older request of the same identifier.
    do { try BGTaskScheduler.shared.submit(request) }
    catch { print("Qiliu live refresh not scheduled: \(error.localizedDescription)") }
  }

  func pairRemote(address: String, code: String) async {
    guard !isUITest, !remoteSyncing else { return }
    remoteSyncing = true
    remoteError = nil
    do {
      let url = try RemoteLiveAlerts.validate(address)
      remoteCredential = try await RemoteLiveAlerts.pair(url: url, code: code)
      remotePaired = true
      remoteReady = false
      remoteSyncedCount = nil
      revision += 1
      cancelPending(subscriptions.map(\.id))
      BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshID)
      state = LiveWatchState()
      persistState()
    } catch {
      remoteError = error.localizedDescription
    }
    remoteSyncing = false
    if remotePaired { await syncRemote() }
  }

  /// Maintain one in-flight request, sync the latest full configuration after
  /// concurrent taps, and retry on the next foreground refresh if offline.
  func syncRemote() async {
    guard !isUITest, let credential = remoteCredential, !remoteSyncing else { return }
    remoteSyncing = true
    defer { remoteSyncing = false }
    repeat {
      let epoch = revision
      do {
        let status = try await RemoteLiveAlerts.sync(credential, enabled: enabled, sources: subscriptions)
        remoteReady = status.pushReady
        remoteSyncedCount = status.rooms.count
        remoteError = nil
      } catch {
        remoteReady = false
        remoteError = error.localizedDescription
      }
      if epoch == revision || Task.isCancelled { return }
    } while true
  }

  func openNotificationURL(_ url: URL) {
    guard url.scheme == "qiliu" else { return }
    if url.host == "pair",
       let code = URLComponents(url: url, resolvingAgainstBaseURL: false)?
         .queryItems?.first(where: { $0.name == "code" })?.value,
       code.count == 32, code.allSatisfy({ $0.isASCII && $0.isHexDigit }) {
      // A link can only pair against the previously selected or build-configured
      // HTTPS service, never an arbitrary host supplied by the URL.
      let address = remoteDefaultURL
      guard !address.isEmpty else { return }
      Task { await pairRemote(address: address, code: code) }
      return
    }
    guard url.host == "live",
          let room = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "room" })?.value,
          let canonical = try? Source.parse(room), canonical.id == room else { return }
    openRoom(room)
  }

  func openRoom(_ id: String) {
    guard isSubscribed(id) else { return }
    pendingRoom = id
  }

  func consumeRoom() -> Source? {
    guard let id = pendingRoom else { return nil }
    pendingRoom = nil
    return subscriptions.first { $0.id == id }
  }
}
