import CoreImage.CIFilterBuiltins
import Security
import SwiftUI

struct BiliProfile: Equatable {
  let name: String
  let avatar: URL?
}

enum BiliSession {
  static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "io.github.kiharari.Qiliu.bilibili",
    kSecAttrAccount as String: "viewer",
  ]
  static func cookie() -> String? {
    if ProcessInfo.processInfo.arguments.contains("-uiTest") { return nil }
    var lookup = query
    lookup[kSecReturnData as String] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }
  static func save(_ value: String) throws {
    var item = query
    let attrs =
      [
        kSecValueData as String: Data(value.utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      ] as [String: Any]
    item.merge(attrs) { _, new in new }
    let status = SecItemAdd(item as CFDictionary, nil)
    if status == errSecSuccess { return }
    guard status == errSecDuplicateItem,
      SecItemUpdate(query as CFDictionary, attrs as CFDictionary) == errSecSuccess
    else { throw Issue("无法保存至钥匙串") }
  }
  static func logout() throws {
    let status = SecItemDelete(query as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw Issue("无法清除本机登录") }
  }
  static func validate(_ value: String) async throws -> BiliProfile {
    let info = try await Resolver.json(
      "https://api.bilibili.com/x/web-interface/nav", headers: ["Cookie": value]
    ).obj("data")
    guard info["isLogin"] as? Bool == true else { throw Issue("登录已过期，请重新登录") }
    let rawFace = info.str("face").replacingOccurrences(of: "http://", with: "https://")
    return BiliProfile(name: info.str("uname"), avatar: URL(string: rawFace))
  }
  static let base = "https://passport.bilibili.com/x/passport-login/web/qrcode/"
  static func generate() async throws -> (image: CGImage, key: String, url: URL) {
    let info = try await Resolver.json(base + "generate").obj("data")
    let rawUrl = info.str("url")
    let key = info.str("qrcode_key")
    let code = CIFilter.qrCodeGenerator()
    code.message = Data(rawUrl.utf8)
    guard !rawUrl.isEmpty, !key.isEmpty, let url = URL(string: rawUrl), let qr = code.outputImage,
      let image = CIContext().createCGImage(qr, from: qr.extent)
    else { throw Issue("登录授权生成失败") }
    return (image, key, url)
  }
  static func poll(_ key: String) async throws -> (String, BiliProfile?) {
    var url = URL(string: base + "poll")!
    url.append(queryItems: [URLQueryItem(name: "qrcode_key", value: key)])
    let (bytes, response) = try await Resolver.request(url.absoluteString)
    let info = (try JSONSerialization.jsonObject(with: bytes) as? Object)?.obj("data") ?? [:]
    switch info.str("code") {
    case "86101": return ("等待在哔哩哔哩中确认登录", nil)
    case "86090": return ("已打开授权页，请在哔哩哔哩中点确认", nil)
    case "0":
      let names = ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5", "sid"]
      var values = [String: String]()
      for item in URLComponents(string: info.str("url"))?.queryItems ?? []
      where names.contains(item.name) {
        values[item.name] = item.value
      }
      for item in HTTPCookie.cookies(
        withResponseHeaderFields: response.allHeaderFields as? [String: String] ?? [:], for: url)
      where names.contains(item.name) {
        values[item.name] = item.value
      }
      guard values["SESSDATA"]?.isEmpty == false else { throw Issue("未收到登录信息") }
      let cookie = values.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
      let profile = try await validate(cookie)
      try Task.checkCancellation()
      try save(cookie)
      return ("已登录", profile)
    default: throw Issue("登录授权已失效，请重新获取")
    }
  }
}

struct LoginView: View {
  @Binding var account: String
  @Binding var avatar: URL?
  @Environment(\.dismiss) var dismiss
  @Environment(\.scenePhase) var scenePhase
  @State private var qr: CGImage?
  @State private var authURL: URL?
  @State private var label = "正在获取登录授权…"
  @State private var copied = false
  @State private var refresh = 0
  @AppStorage("ice") private var ice = false
  private var palette: QiliuPalette { QiliuPalette(ice: ice) }
  private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  private func openInBilibiliApp() {
    guard let authURL else { return }
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&=?+")
    let encoded = authURL.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) ?? authURL.absoluteString
    if let appURL = URL(string: "bilibili://browser/?url=\(encoded)") {
      UIApplication.shared.open(appURL) { opened in
        if !opened {
          UIApplication.shared.open(authURL)
        }
      }
    } else {
      UIApplication.shared.open(authURL)
    }
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 22) {
          VStack(spacing: 14) {
            Circle()
              .fill(palette.fill)
              .frame(width: 64, height: 64)
              .overlay(
                Image(systemName: "person.badge.key.fill")
                  .font(.system(size: 26))
                  .foregroundStyle(.tint)
              )

            Text("授权登录哔哩哔哩")
              .font(.title3.weight(.semibold))

            Text("将跳转至本机哔哩哔哩 App 确认授权，确认后切回栖流即可自动同步账号与高画质权限。")
              .font(.subheadline)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.center)
              .padding(.horizontal, 8)
          }
          .padding(.top, isPad ? 8 : 24)

          if authURL != nil {
            Button {
              openInBilibiliApp()
            } label: {
              Label("打开哔哩哔哩确认登录", systemImage: "arrow.up.forward.app.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(palette.onAccent)
          } else {
            ProgressView()
              .frame(height: 52)
          }

          Text(label)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)

          if isPad {
            VStack(spacing: 12) {
              Group {
                if let qr {
                  Image(decorative: qr, scale: 1)
                    .interpolation(.none)
                    .resizable()
                    .padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                } else {
                  ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 16))
                }
              }
              .frame(width: 196, height: 196)
              Text("也可以用手机哔哩哔哩扫码登录")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .background(palette.fillSubtle, in: RoundedRectangle(cornerRadius: 16))
          }

          HStack(spacing: 12) {
            if let authURL {
              Button(copied ? "已复制链接" : "复制授权链接") {
                UIPasteboard.general.string = authURL.absoluteString
                copied = true
              }
              .buttonStyle(.bordered)
            }
            Button("重新获取授权") {
              copied = false
              refresh += 1
            }
            .buttonStyle(.bordered)
          }
        }
        .padding(22)
      }
      .navigationTitle("哔哩哔哩登录")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("关闭") { dismiss() }
        }
      }
      .task(id: refresh) {
        qr = nil
        authURL = nil
        label = "正在获取登录授权…"
        do {
          let generated = try await BiliSession.generate()
          try Task.checkCancellation()
          qr = generated.image
          authURL = generated.url
          label = "等待在哔哩哔哩中确认登录"
          let deadline = Date().addingTimeInterval(180)
          while Date() < deadline {
            try await Task.sleep(for: .seconds(scenePhase == .active ? 1.5 : 2.5))
            let (status, profile) = try await BiliSession.poll(generated.key)
            try Task.checkCancellation()
            label = status
            if let profile {
              account = profile.name
              avatar = profile.avatar
              dismiss()
              return
            }
          }
          throw Issue("登录授权已过期，请重新获取")
        } catch {
          if !Task.isCancelled {
            qr = nil
            authURL = nil
            label = error.localizedDescription
          }
        }
      }
    }
  }
}
