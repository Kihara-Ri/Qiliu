import SwiftUI

struct TVQuickRegionsSheet: View {
  @Environment(\.dismiss) var dismiss
  @Binding var stored: String
  let available: [String]
  @State private var search = ""

  private var selected: [String] { TVQuickRegions.current(stored) }
  private var candidates: [String] {
    let all = Set(available + selected + ["CN", "JP"] + Locale.Region.isoRegions.map(\.identifier))
    return all.filter {
      $0.count == 2 && (search.isEmpty || TVDirectoryCatalog.regionName($0).localizedCaseInsensitiveContains(search)
        || $0.localizedCaseInsensitiveContains(search))
    }.sorted {
      let a = selected.firstIndex(of: $0) ?? Int.max, b = selected.firstIndex(of: $1) ?? Int.max
      if a != b { return a < b }
      return TVDirectoryCatalog.regionName($0).localizedStandardCompare(TVDirectoryCatalog.regionName($1)) == .orderedAscending
    }
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(candidates, id: \.self) { country in
            Button {
              var next = selected
              if let index = next.firstIndex(of: country) { next.remove(at: index) }
              else if next.count < TVQuickRegions.limit { next.append(country) }
              stored = TVQuickRegions.encode(next)
            } label: {
              HStack {
                Text(TVDirectoryCatalog.flag(country)).accessibilityHidden(true)
                Text(TVDirectoryCatalog.regionName(country))
                Spacer()
                if selected.contains(country) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint) }
              }
            }
            .disabled(selected.count >= TVQuickRegions.limit && !selected.contains(country))
          }
        } header: {
          Text("最多 \(TVQuickRegions.limit) 个地区")
        } footer: {
          Text("只改变常用页的快捷入口，所有地区仍可在全部频道中找到。")
        }
        Button("恢复自动建议") { stored = TVQuickRegions.automatic }
      }
      .searchable(text: $search, prompt: "搜索国家或地区")
      .navigationTitle("编辑常用地区")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
    }
  }
}
