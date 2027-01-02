# 云屿壁纸 · YunYu Wallpaper

云屿壁纸支持图片和视频壁纸、多屏独立设置、自动切换与季节装饰。macOS 与 iPhone、iPad 客户端共用一个 SwiftUI 工程，图库服务使用 Next.js。各客户端独立构建，服务端使用 pnpm 工作区。仅开发 macOS 时无需安装 Node.js。

[文档导航](docs/README.md) · [产品设计](docs/产品设计/README.md) · [技术架构](docs/技术架构/README.md) · [接口](docs/API接口/README.md) · [部署运维](deploy/README.md) · [知识库](docs/知识库/README.md)

## 开发入口

| 目录 | 用途 | 当前状态 |
| --- | --- | --- |
| [apps/apple](apps/apple/README.md) | 一个 Xcode 工程、两个原生应用 Target | [macOS](apps/apple/macOS/README.md) · [iPhone 与 iPad](apps/apple/iOS/README.md) · [共享图库](apps/apple/Shared/README.md) |
| [apps/server](apps/server/README.md) | Next.js 服务 | [访客网站](docs/产品设计/README.md#访客网站)、[管理后台](docs/产品设计/管理后台/README.md)、图库和发布接口 |
| [系统配置](apps/server/src/app/admin/config/) | 一项配置一条记录，按平台合并默认值和覆盖值 | [本地管理](http://127.0.0.1:16666/admin/config) · [配置指南](docs/知识库/跨端/系统配置.md) |
| [在线客服](apps/server/src/app/layout.tsx) | Knocket 支持网站和 macOS，云屿管理后台分别控制入口 | [配置与验证](docs/知识库/跨端/Knocket在线客服.md) |
| [Windows](apps/windows/README.md) | .NET 10、WinUI 3 | 图库、沉浸预览、静态和视频壁纸 · [自动构建与下载](apps/windows/README.md#github-自动构建) |
| [Android](apps/android/) | 原生客户端 | 预留目录，尚未初始化平台工程 |
| [packages/api-contracts](packages/api-contracts/openapi.yaml) | 多端接口定义 | OpenAPI 图库与发布契约 |
| [media-processing](packages/media-processing/) · [storage](packages/storage/) | 媒体处理与存储 | 媒体工具共享静态图规格与主色采样，存储模块预留 |
| [tools/admin](tools/admin/) | [yunyu-wallpaper-admin](.agents/skills/yunyu-wallpaper-admin/SKILL.md) | [Agent 后台管理](docs/API接口/Agent后台管理.md)，从根目录运行 `pnpm -s admin --help` |
| [tools](tools/) | [图片](tools/image/) · [视频](tools/video/) · [生图](tools/generate/) · [发布](tools/publish/) | 静态图多尺寸生成、作品检查、R2 发布和本地旧文件清理 |
| [deploy](deploy/README.md) | [1Panel](deploy/1panel/README.md) · [Docker](deploy/docker/) · [Cloudflare Workers](deploy/cloudflare/) | 镜像发布、编排、验证及客户端安装 |

### Apple 客户端

```sh
open apps/apple/YunYuWallpaper.xcodeproj
```

- Mac 选择 `YunYuWallpaperMac` 和 My Mac。最低 macOS 26.2，构建产物为 `YunYuWallpaper.app`。详见[更改图库地址](apps/apple/macOS/README.md#云屿图库地址)与[安装和更新](deploy/macos/README.md)。
- iPhone 和 iPad 选择 `YunYuWallpaperMobile` 和 iOS 18 及以上设备或模拟器。详见[浏览与保存](docs/产品设计/iOS/README.md)和[签名说明](apps/apple/iOS/README.md)。
- 两端在 `apps/apple/` 运行[构建和检查](apps/apple/README.md#构建和检查)。移动端联网测试单独使用 `GalleryLive`。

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
