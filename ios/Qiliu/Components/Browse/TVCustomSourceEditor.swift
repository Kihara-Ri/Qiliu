import SwiftUI
import UniformTypeIdentifiers

struct TVCustomSourceEditor: View {
  @Environment(\.dismiss) var dismiss
  let existing: Source?
  let allEntries: [Source]
  let onSave: (Source) -> Void
  @State private var title: String
  @State private var address: String
  @State private var country: String
  @State private var category: String
  @State private var error = ""

  init(existing: Source?, allEntries: [Source], defaultCountry: String = "", onSave: @escaping (Source) -> Void) {
    self.existing = existing
    self.allEntries = allEntries
    self.onSave = onSave
    _title = State(initialValue: existing?.title ?? "")
    _address = State(initialValue: existing?.lines.first?.absoluteString ?? "")
    _country = State(initialValue: existing == nil ? defaultCountry : existing?.country ?? "")
    _category = State(initialValue: existing?.categories?.first ?? "")
  }

  var body: some View {
    NavigationStack {
      Form {
        Section("频道") {
          TextField("名称", text: $title).accessibilityIdentifier("customTVName")
          TextField("HTTPS 直播地址", text: $address)
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .accessibilityIdentifier("customTVAddress")
          Picker("地区", selection: $country) {
            Text("未分类").tag("")
            ForEach(Set(Locale.Region.isoRegions.map(\.identifier)).filter { $0.count == 2 }.sorted {
              TVDirectoryCatalog.regionName($0).localizedStandardCompare(TVDirectoryCatalog.regionName($1)) == .orderedAscending
            }, id: \.self) { Text(TVDirectoryCatalog.regionName($0)).tag($0) }
          }
          TextField("类型（可选）", text: $category)
        }
        Section {
          Text("地址由你提供，只在本机保存。添加时不会连接或播放，来源和可播性尚未验证。")
            .font(.footnote).foregroundStyle(.secondary)
          if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
      }
      .navigationTitle(existing == nil ? "添加自定义频道" : "编辑自定义频道")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("保存") {
            guard let url = TVCustomSources.validatedURL(address),
              let source = TVCustomSources.entry(name: title, url: url, country: country,
                categories: category, existingID: existing?.id) else {
              error = "请输入频道名称和有效的 HTTPS 地址。"; return
            }
            guard !TVCustomSources.duplicate(source, in: allEntries) else {
              error = "已添加这个地址。"; return
            }
            onSave(source)
            dismiss()
          }.accessibilityIdentifier("saveCustomTV")
        }
      }
    }
  }
}

/// The collection of user-supplied sources is managed separately from bookmarks.
struct TVCustomSourceManager: View {
  @Environment(\.dismiss) var dismiss
  @Binding var entries: [Source]
  var defaultCountry: String = ""
  private struct EditRequest: Identifiable { let id = UUID(); let source: Source? }
  @State private var editor: EditRequest?
  @State private var importing = false
  @State private var resultMessage = ""
  @State private var showingResult = false
  @State private var deleting: Source?
  @State private var catalogAddress: String = TVRouteCatalog.configuredAddress(store: TVDirectoryStorage.defaults)
  @State private var catalogMessage = ""
  @State private var confirmCatalog = false

  var body: some View {
    NavigationStack {
      List {
        Section("添加来源") {
          Button { editor = EditRequest(source: nil) } label: {
            Label("手动添加", systemImage: "plus")
          }.accessibilityIdentifier("addCustomTV")
          .disabled(entries.count >= TVCustomSources.maximumSources)
          Button { importing = true } label: {
            Label("导入 M3U 文件", systemImage: "document.badge.plus")
          }
          .disabled(entries.count >= TVCustomSources.maximumSources)
          Text("最多 200 个频道。仅导入本地 M3U 频道列表，最大 1 MB，不会读取媒体分片。" + (defaultCountry.isEmpty ? "" : " 新增频道默认归入" + TVDirectoryCatalog.regionName(defaultCountry) + "。"))
            .font(.caption).foregroundStyle(.secondary)
        }
        Section("可信线路目录") {
          TextField("HTTPS JSON 线路目录（可选）", text: $catalogAddress)
            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            .accessibilityIdentifier("trustedTVRouteCatalog")
          Button("保存目录") {
            if catalogAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
              TVDirectoryStorage.defaults.set("", forKey: TVRouteCatalog.preferenceKey)
              catalogMessage = "已停用远程目录，保留应用内公布的线路。"
            } else if let url = URL(string: catalogAddress.trimmingCharacters(in: .whitespacesAndNewlines)),
              TVManagedRoute.validHTTPS(url), url.pathExtension.lowercased() == "json" {
              confirmCatalog = true
            } else {
              catalogMessage = "请输入不包含身份凭据的 HTTPS .json 地址。"
            }
          }
          Text("适用于 CCTV-1 / CCTV-13。仅添加你信任并确认有权观看的线路目录；打开频道时自动更新和检查，源站拒绝访问不会被绕过。")
            .font(.caption).foregroundStyle(.secondary)
          if !catalogMessage.isEmpty { Text(catalogMessage).font(.caption).foregroundStyle(.secondary) }
        }
        Section("自定义频道") {
          ForEach(entries) { source in
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(source.title)
                Text("待验证 · " + (source.country.map(TVDirectoryCatalog.regionName) ?? "未分类"))
                  .font(.caption).foregroundStyle(.secondary)
              }
              Spacer()
              Button("编辑") { editor = EditRequest(source: source) }
                .buttonStyle(.borderless)
              Button(role: .destructive) { deleting = source } label: {
                Image(systemName: "trash")
              }.buttonStyle(.borderless).accessibilityLabel("删除 \(source.title)")
            }
          }
        }
      }
      .navigationTitle("管理自定义频道")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
      .sheet(item: $editor) { request in
        TVCustomSourceEditor(existing: request.source, allEntries: entries, defaultCountry: defaultCountry) { source in
          if let index = entries.firstIndex(where: { $0.id == source.id }) {
            entries[index] = source
          } else if entries.count < TVCustomSources.maximumSources { entries.append(source) }
          TVCustomSources.save(entries, store: TVDirectoryStorage.defaults)
        }
      }
      .fileImporter(isPresented: $importing,
        allowedContentTypes: [UTType(filenameExtension: "m3u") ?? .plainText, UTType(filenameExtension: "m3u8") ?? .plainText, .plainText]) {
        answer in
        do {
          let url = try answer.get()
          let access = url.startAccessingSecurityScopedResource()
          defer { if access { url.stopAccessingSecurityScopedResource() } }
          let file = try FileHandle(forReadingFrom: url)
          defer { try? file.close() }
          let bytes = try file.read(upToCount: TVCustomSources.maximumFileBytes + 1) ?? Data()
          let result = try TVCustomSources.parseM3U(bytes, existing: entries, defaultCountry: defaultCountry)
          entries.append(contentsOf: result.sources)
          TVCustomSources.save(entries, store: TVDirectoryStorage.defaults)
          resultMessage = "新增 \(result.sources.count) 个，跳过重复 \(result.duplicates) 个，未导入 \(result.rejected) 个。全部尚未验证。"
        } catch {
          resultMessage = (error as? Issue)?.localizedDescription ?? "未能读取该文件。"
        }
        showingResult = true
      }
      .alert("导入结果", isPresented: $showingResult) { Button("好", role: .cancel) {} } message: { Text(resultMessage) }
      .alert("信任此线路目录？", isPresented: $confirmCatalog) {
        Button("保存并信任") {
          let address = catalogAddress.trimmingCharacters(in: .whitespacesAndNewlines)
          TVDirectoryStorage.defaults.set(address, forKey: TVRouteCatalog.preferenceKey)
          catalogAddress = address
          catalogMessage = "目录已保存；下次打开频道时刷新。"
        }
        Button("取消", role: .cancel) {}
      } message: {
        Text("栖流会定期读取此目录并尝试其中公开、授权的 HTTPS 直播线路。请只使用你控制或已确认可信的目录。")
      }
      .confirmationDialog("删除自定义频道？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
        Button("删除", role: .destructive) {
          if let deleting {
            entries.removeAll { $0.id == deleting.id }
            TVCustomSources.save(entries, store: TVDirectoryStorage.defaults)
            TVViewingHistory.remove(deleting, store: TVDirectoryStorage.defaults)
          }
          deleting = nil
        }
        Button("取消", role: .cancel) {}
      }
    }
  }
}
