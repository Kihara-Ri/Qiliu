import Foundation
import Security

/// Server settings are independent of platform accounts. Only the canonical room
/// identifier, title and explicit reminder preference are sent to the paired server.
private final class NotifyNoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }
}

struct RemoteLiveAlerts {
  struct Credential: Codable {
    let baseURL: URL
    let token: String
  }
  struct Status: Decodable {
    struct SyncedRoom: Decodable { let id: String }
    let enabled: Bool
    let pushReady: Bool
    let lastSync: Int
    let rooms: [SyncedRoom]
  }
  struct Room: Encodable {
    let id: String
    let title: String
  }
  struct Snapshot: Encodable {
    let enabled: Bool
    let rooms: [Room]
  }
  struct Pair: Encodable { let code: String; let role = "native" }
  struct Token: Decodable { let token: String }
  struct RemoteError: Decodable { let error: String }
  private static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "Qiliu.LiveAlerts.Server",
    kSecAttrAccount as String: "owner"
  ]
  private static let session = URLSession(configuration: .ephemeral)
  static var defaultURL: String {
    Bundle.main.object(forInfoDictionaryKey: "QiliuNotifyDefaultURL") as? String ?? ""
  }
  static func validate(_ input: String) throws -> URL {
    let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let c = URLComponents(string: value), c.scheme == "https", c.host != nil,
          c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
          let url = c.url else { throw Issue("请输入 HTTPS 通知服务地址") }
    return url.absoluteString.hasSuffix("/") ? url : url.appendingPathComponent("")
  }
  static func read() -> Credential? {
    var q = query
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess,
          let data = item as? Data else { return nil }
    return try? JSONDecoder().decode(Credential.self, from: data)
  }
  static func save(_ credential: Credential) throws {
    let data = try JSONEncoder().encode(credential)
    let attributes = [kSecValueData as String: data]
    var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if status == errSecItemNotFound {
      var entry = query
      entry[kSecValueData as String] = data
      entry[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      status = SecItemAdd(entry as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw Issue("无法在钥匙串保存配对凭证") }
  }
  private static func request<T: Encodable, R: Decodable>(
    base: URL, endpoint: String, method: String, body: T, token: String? = nil
  ) async throws -> R {
    var req = URLRequest(url: base.appendingPathComponent("api").appendingPathComponent(endpoint),
                         cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
    req.httpMethod = method
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("1", forHTTPHeaderField: "X-Qiliu-Client")
    if let token { req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    req.httpBody = try JSONEncoder().encode(body)
    let (data, response) = try await session.data(for: req, delegate: NotifyNoRedirect())
    guard let http = response as? HTTPURLResponse else { throw Issue("服务器响应无效") }
    guard (200...299).contains(http.statusCode) else {
      let msg = (try? JSONDecoder().decode(RemoteError.self, from: data))?.error
      throw Issue(msg ?? "通知服务器 HTTP \(http.statusCode)")
    }
    return try JSONDecoder().decode(R.self, from: data)
  }
  static func pair(url: URL, code: String) async throws -> Credential {
    let result: Token = try await request(base: url, endpoint: "pair", method: "POST", body: Pair(code: code))
    let credential = Credential(baseURL: url, token: result.token)
    try save(credential)
    return credential
  }
  static func sync(_ credential: Credential, enabled: Bool, sources: [Source]) async throws -> Status {
    try await request(base: credential.baseURL, endpoint: "rooms", method: "PUT",
                      body: Snapshot(enabled: enabled, rooms: sources.map { Room(id: $0.id, title: $0.displayTitle) }),
                      token: credential.token)
  }
}
