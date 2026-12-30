import Foundation

/// macOS 的本地素材与屏幕选项不进入共享图库。
extension YunYuFavorite {
    /// 在线筛选沿用本地类型选择，搜索同时匹配标题、分类和作品标识。
    func matches(_ text: String, type: MediaType?) -> Bool {
        if type == .image && !hasImage || type == .video && !hasVideo { return false }
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [title, categoryName, slug].contains { $0.localizedStandardContains(term) }
    }
}
