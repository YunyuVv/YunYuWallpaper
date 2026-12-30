import SwiftUI

/// 两端均由页面查询收藏，再向卡片和详情传递键集合，避免为每张卡片单独查询数据库。
extension EnvironmentValues {
    @Entry var yunYuFavoriteKeys: Set<String> = []
}
