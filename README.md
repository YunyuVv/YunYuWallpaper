# 云屿壁纸 · YunYu Wallpaper

云屿壁纸支持图片和视频壁纸、多屏独立设置、自动切换与季节装饰。macOS 客户端使用 SwiftUI，图库服务使用 Next.js。各客户端独立构建，服务端使用 pnpm 工作区。仅开发 macOS 时无需安装 Node.js。

## 开发入口

| 目录 | 用途 | 当前状态 |
| --- | --- | --- |
| [apps/macos](apps/macos/README.md) | SwiftUI 壁纸客户端、独立测试和检查脚本 | 现有工程，使用 [Xcode 打开](apps/macos/wallpaper.xcodeproj) |
| [apps/server](apps/server/README.md) | Next.js 服务 | 健康检查、图库分页、壁纸详情和发布接口 |
| [Windows](apps/windows/) · [iOS](apps/ios/) · [Android](apps/android/) | 各平台原生客户端 | 预留目录，尚未初始化平台工程 |
| [packages/api-contracts](packages/api-contracts/openapi.yaml) | 多端接口定义 | OpenAPI 图库与发布契约 |
| [apple-core](packages/apple-core/) · [media-processing](packages/media-processing/) · [storage](packages/storage/) | Apple 公共逻辑、媒体处理与存储 | 模块边界说明 |
| [tools](tools/) | [图片](tools/image/) · [视频](tools/video/) · [生图](tools/generate/) · [发布](tools/publish/) | 已有单件作品检查与 R2 发布命令 |
| [deploy](deploy/) | [Docker](deploy/docker/) · [Cloudflare Workers](deploy/cloudflare/) | 构建配置与本地验证方法 |

### macOS

```sh
open apps/macos/wallpaper.xcodeproj
```

在 Xcode 选择 `wallpaper` scheme 和 My Mac，构建产物为 `YunYuWallpaper.app`。命令行构建及各项检查见 [macOS 开发指南](apps/macos/AGENTS.md)，其中命令从 `apps/macos/` 执行。

### Next.js

使用 Node.js 24 和 pnpm 10.20.0，从仓库根目录执行。

```sh
pnpm install --frozen-lockfile --ignore-scripts
pnpm dev:server
```

访问 [本地健康检查](http://localhost:3000/api/v1/health)。切换部署方式前参阅[服务端说明](apps/server/README.md)。

## 素材与发布

- [壁纸素材](壁纸素材/README.md) 保存候选与成品，[assets](assets/) 保存品牌设计资源。应用专用资源留在各自工程内。
- 新版客户端默认读取本仓库的 [version/version.json](version/version.json)。已保存的更新源保持不变。历史版本的下载链接仍指向原仓库的实际 Release。
- [GitHub Actions](.github/workflows/) 中的 DMG 工作流只在各自发布分支收到相关代码、工程或工作流变更时自动触发，支持手动运行。
- [产品设计](docs/产品设计/) · [技术架构](docs/技术架构/) · [API 接口](docs/API接口/) · [部署运维](docs/部署运维/) · [项目知识库](docs/知识库/)。历史方案保留在 [AI](AI/) 与 [docs/superpowers](docs/superpowers/)，其中早期 macOS 工程和脚本路径以现在的 `apps/macos/` 为基准。
