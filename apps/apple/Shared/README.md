# Apple 客户端共享图库

[统一工程](../README.md)中的两个应用 Target 直接编译本目录下的共享代码。这样 SwiftData 收藏模型仍属于各自的应用模块，macOS 既有存储位置和独立检查脚本保持不变。这里没有独立 Swift Package 或第三方依赖。

| 文件 | 职责 |
| --- | --- |
| [YunYuCatalog.swift](Models/YunYuCatalog.swift) | 公开接口模型、设备类型、筛选、预览规格和连续预览队列 |
| [YunYuCatalogConfiguration.swift](Services/YunYuCatalogConfiguration.swift) | 默认地址与调试地址校验，macOS 可保存手动切换的来源 |
| [YunYuCatalogService.swift](Networking/YunYuCatalogService.swift) | 公开请求、预览降采样、签名过期刷新、成品下载与校验 |
| [YunYuCatalogStore.swift](Gallery/YunYuCatalogStore.swift) | 推荐、搜索、分类和专题分页、重试和快照回显 |
| [YunYuDiskCache.swift](Services/YunYuDiskCache.swift) | 按 URL 管理公开响应和预览，带容量上限和清理代次 |
| [YunYuFavorite.swift](Models/YunYuFavorite.swift) | SwiftData 收藏快照、唯一键与增删逻辑 |
| [YunYuFavoriteKeys.swift](Components/YunYuFavoriteKeys.swift) | 共享 SwiftUI 环境值，向卡片和详情传入页面查询的收藏键 |
| [AppIcon](Resources/Assets.xcassets/AppIcon.appiconset/) | iPhone、iPad 与 Mac 的应用图标，同一份 1024 像素原图 |

`YunYuCatalogService` 的目标在初始化时确定，默认 `desktop`。移动端按 `phone`、`tablet` 或用户选择的 `desktop` 重新发起查询。新增目标相关接口须一并检查列表、详情、过期链接重取和缓存键。接口见 [OpenAPI](../../../packages/api-contracts/openapi.yaml)。

两端各自管理界面、数据库和文件去向。屏幕推荐、桌面导入、素材筛选留在 [macOS](../../../docs/技术架构/macOS/README.md)，相册权限和系统导出留在 [iOS](../../../docs/技术架构/iOS/README.md)。新增共享文件后[重新生成工程](../README.md#工程维护)，验证 [iOS 单元测试](../iOS/README.md)及 [macOS 图库检查](../scripts/check-wallpaper-gallery.sh)。
