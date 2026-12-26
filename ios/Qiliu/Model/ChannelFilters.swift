/// 电视频道目录的筛选条件。空字符串表示「全部」。
struct ChannelFilters: Equatable {
  var country = ""
  var language = ""
  var category = ""

  var isEmpty: Bool { country.isEmpty && language.isEmpty && category.isEmpty }

  func matches(_ source: Source) -> Bool {
    (country.isEmpty || source.country == country)
      && (language.isEmpty || source.languages?.contains(language) == true)
      && (category.isEmpty || source.categories?.contains(category) == true)
  }
}
