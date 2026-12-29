# 云屿壁纸 · YunYu Wallpaper

云屿壁纸支持图片和视频壁纸、多屏独立设置、自动切换与季节装饰。macOS 客户端使用 SwiftUI，图库服务使用 Next.js。各客户端独立构建，服务端使用 pnpm 工作区。仅开发 macOS 时无需安装 Node.js。

[文档导航](docs/README.md) · [产品设计](docs/产品设计/README.md) · [技术架构](docs/技术架构/README.md) · [接口](docs/API接口/README.md) · [部署运维](deploy/README.md) · [知识库](docs/知识库/README.md)

## 开发入口

| 目录 | 用途 | 当前状态 |
| --- | --- | --- |
| [apps/macos](apps/macos/README.md) | SwiftUI 壁纸客户端、独立测试和检查脚本 | 默认连接正式图库，支持[更改服务地址](apps/macos/README.md#云屿图库地址)，使用 [Xcode 打开](apps/macos/wallpaper.xcodeproj) |
| [apps/server](apps/server/README.md) | Next.js 服务 | [访客网站](docs/产品设计/README.md#访客网站)、[管理后台](docs/产品设计/管理后台/README.md)、图库和发布接口 |
| [Windows](apps/windows/) · [iOS](apps/ios/) · [Android](apps/android/) | 各平台原生客户端 | 预留目录，尚未初始化平台工程 |
| [packages/api-contracts](packages/api-contracts/openapi.yaml) | 多端接口定义 | OpenAPI 图库与发布契约 |
| [apple-core](packages/apple-core/) · [media-processing](packages/media-processing/) · [storage](packages/storage/) | Apple 公共逻辑、媒体处理与存储 | 共享静态图规格与主色采样，其他模块预留 |
| [tools/admin](tools/admin/) | [yunyu-wallpaper-admin](.agents/skills/yunyu-wallpaper-admin/SKILL.md) | [Agent 后台管理](docs/API接口/Agent后台管理.md)，从根目录运行 `pnpm -s admin --help` |
| [tools](tools/) | [图片](tools/image/) · [视频](tools/video/) · [生图](tools/generate/) · [发布](tools/publish/) | 静态图多尺寸生成、作品检查、R2 发布和本地旧文件清理 |
| [deploy](deploy/README.md) | [1Panel](deploy/1panel/README.md) · [Docker](deploy/docker/) · [Cloudflare Workers](deploy/cloudflare/) | 镜像发布、编排、验证及客户端安装 |

### macOS

```sh
open apps/macos/wallpaper.xcodeproj
```

在 Xcode 选择 `wallpaper` scheme 和 My Mac，构建产物为 `YunYuWallpaper.app`。Bundle ID 为 `com.biliww.yunyuwallpaper`，旧测试版数据不自动迁入，详见[安装与更新](deploy/macos/README.md)。命令行构建及各项检查见 [macOS 开发指南](apps/macos/AGENTS.md)，其中命令从 `apps/macos/` 执行。

### Next.js

使用 Node.js 24 和 pnpm 10.20.0，从仓库根目录执行。

```sh
pnpm install --frozen-lockfile --ignore-scripts
pnpm dev:server
```

开发服务固定监听本机 16666 端口，可访问[壁纸网站](http://localhost:16666/)、[管理后台](http://localhost:16666/admin)和[健康检查](http://localhost:16666/api/v1/health)。首次使用图库需另行初始化本地 D1，网页管理需设置管理员密码，命令行发布另配令牌，详见[服务端说明](apps/server/README.md)。

## 素材与发布

- 本地 `壁纸素材/` 保存候选、成品与索引，按[归档规范](docs/知识库/壁纸生产/壁纸生产流程与模型选择.md)管理，不纳入 Git，[assets](assets/) 保存品牌设计资源。应用专用资源留在各自工程内。
- 新版客户端默认读取本仓库的 [version/version.json](version/version.json)。已保存的更新源保持不变。历史版本的下载链接仍指向原仓库的实际 Release。
- [按项目自动发布](deploy/README.md#main-自动发布)。推送 `main` 时，服务端改动自动发布 Worker 和 GHCR 双架构镜像，macOS 仅在工程版本升高时自动打包。
