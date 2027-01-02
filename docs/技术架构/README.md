# 技术架构与工程目录

仓库包含独立构建的 macOS 和 iOS 客户端、Next.js 图库服务和本地发布工具。macOS Debug 和 Release 默认访问正式图库的公开桌面接口，可在设置中切换服务源。SwiftData 保存本机素材、相册、规则及屏幕配置，服务端数据库保存发布目录与管理会话，两者没有自动同步。服务不可用时，本地壁纸仍可切换。

## 技术栈与运行边界

| 工程 | 当前技术及用途 | 开发入口 |
| --- | --- | --- |
| macOS | Swift 6、SwiftUI 与 AppKit 管理界面和桌面窗口，SwiftData 保存本地数据，AVFoundation 处理视频 | [源码地图](macOS/README.md) · [构建与专项检查](../../apps/apple/AGENTS.md) |
| iPhone 与 iPad | SwiftUI 自适应导航，SwiftData 本地收藏，PhotoKit 添加照片，系统面板导出 | [源码地图](iOS/README.md) · [构建与验证](../../apps/apple/iOS/README.md) |
| 访客网站 | Next.js 独立路由、服务端首屏与 React 交互组件，CSS Modules 隔离页面样式，默认读取本站桌面图库，支持单独[配置外部 API](../../apps/server/README.md#网页图库地址) | [访客网站源码与数据流](服务端/README.md#访客网站) · [用户流程](../产品设计/README.md#访客网站) |
| 管理后台 | Next.js App Router、React、TypeScript 和 CSS。浏览器用 Canvas 和 Mediabunny 处理媒体，服务端无需安装转码程序 | [后台与服务端源码地图](服务端/README.md) · [操作流程](../产品设计/管理后台/README.md) |
| 图库 API | Next.js 路由共用校验和业务逻辑。Workers 使用 D1 和 R2 绑定，Node 容器使用 PostgreSQL 和 R2 S3 接口 | [本地启动与检查](../../apps/server/README.md) · [环境配置](../../deploy/README.md) |
| Agent 后台管理 | [项目 Skill](../../.agents/skills/yunyu-wallpaper-admin/SKILL.md) 指引 [Node CLI](../../tools/admin/index.mjs) 调用独立 Bearer API，复用网页后台的作品与上传逻辑，无需 MCP 服务 | [命令与权限](../API接口/Agent后台管理.md) |
| 命令行发布 | Node.js 与本机 FFmpeg 生成图片，ffprobe 检查成品，支持一次登记多设备规格。工具直接上传文件，再调用服务端登记清单 | [发布说明](../../tools/publish/README.md) · [清单示例](../../tools/publish/example.json) |

[根依赖清单](../../package.json)定义 pnpm 版本与服务端命令，[工作区配置](../../pnpm-workspace.yaml)覆盖 `apps/server`、`packages/*` 和 `tools/*`。实际安装版本见[锁文件](../../pnpm-lock.yaml)。[Apple 工程](../../apps/apple/README.md)用 XcodeGen 的 [project.yml](../../apps/apple/project.yml) 维护两个应用 Target。桌面端和移动端共用 Bundle ID `com.biliww.yunyuwallpaper`，分别指定 Swift 模块名、版本、签名和系统权限。两端直接编译 Shared，保留各自的数据库和素材路径。

## 目录职责

| 位置 | 内容与边界 |
| --- | --- |
| [apps/server/](../../apps/server/) | 同一 Next.js 工程提供访客网站、管理页面、管理接口、公开图库接口与发布接口，包含数据库迁移和测试 |
| [apps/apple/](../../apps/apple/README.md) | [macOS](../../apps/apple/macOS/) 与 [iOS](../../apps/apple/iOS/) 各有应用入口。[Shared](../../apps/apple/Shared/README.md) 保存公共图库、收藏状态与图标，独立检查和测试分别放在 [scripts](../../apps/apple/scripts/) 和 [Tests](../../apps/apple/Tests/)。详见[开发指南](../../apps/apple/AGENTS.md) |
| [apps/windows/](../../apps/windows/README.md#源码地图) | WinUI 3 窗口、Windows 静态桌面接口及 MediaPlayer 单屏视频图层，.NET 10 类库处理图库、校验、存储和播放策略 |
| [apps/android/](../../apps/android/) | 仅预留平台说明，尚未初始化工程 |
| [packages/api-contracts/](../../packages/api-contracts/openapi.yaml) | 多端使用的图库与 CLI 发布契约。网页私有接口另见 [API 说明](../API接口/README.md) |
| [media-processing/](../../packages/media-processing/)、[storage/](../../packages/storage/) | media-processing 提供[静态图规格与采色](../../packages/media-processing/image.mjs)，storage 预留。存储客户端和清单校验仍在服务端源码中 |
| [tools/publish/](../../tools/publish/) | 发布命令与本机旧文件清理。[image/](../../tools/image/) 提供图片处理，[video/](../../tools/video/) 和 [generate/](../../tools/generate/) 仅预留入口 |
| [assets/](../../assets/) 与 本地 `壁纸素材/` | 品牌设计源文件纳入 Git，壁纸候选图、成品和素材索引仅在本地保存。归档不会自动发布到图库，应用与服务仅打包自身需要的资源 |
| [deploy/](../../deploy/) | [Docker](../../deploy/docker/README.md)、[1Panel](../../deploy/1panel/README.md) 与 [Cloudflare](../../deploy/cloudflare/README.md) 运行指引。镜像和 Worker 构建入口在服务端工程 |
| [.github/workflows/](../../.github/workflows/) 与 [version/](../../version/version.json) | [API 镜像发布](../../.github/workflows/api-image.yml)、[Windows x64 自动构建](../../.github/workflows/build-windows.yml)、macOS 安装包工作流与客户端更新清单，保留旧版本读取的路径 |
| [docs/](../README.md) | 当前架构、产品行为、接口、运维、开发计划与验证记录，维护要求见[仓库规范](../../AGENTS.md) |
| 本地 `localDocs/` | 仅在本机暂存账号资源清单等私有资料，由 Git 忽略，不随仓库分发 |

## 关键数据流
- **在线客服**　[云屿后台](../产品设计/管理后台/README.md#内容组织与设置)通过[系统配置](../知识库/跨端/系统配置.md)分别控制网站和 Mac 的显示开关。客户端按平台读取[公开生效值](../../apps/server/src/app/api/v1/config/route.ts)。[网站根布局](../../apps/server/src/app/layout.tsx)与 [Mac 随包页面](../../apps/server/public/support/chat.html)共用构建时的[公开脚本地址](../../apps/server/public/support/knocket.json)。消息由 Knocket 处理，不进入图库数据库。[启用和验证](../知识库/跨端/Knocket在线客服.md)。

- **本地使用**　导入文件后，macOS 记录素材信息与访问授权。用户选择或规则触发后，图片交给系统桌面，视频由逐屏播放器管理。Bing 和 Pexels 有各自的在线请求入口。
- **macOS 在线浏览**　进入「发现」或「云屿图库」时优先读取桌面首页缓存，过期时异步刷新。「发现」可直接设置精选壁纸，空库离线时可使用内置图。在线收藏保存在本机 SwiftData 中，无需下载成品。用户可按需浏览精选、分类、专题及搜索结果，查看详情后由用户选择成品。图片按目标屏幕推荐规格，网页管理端可为新上传的视频生成独立短片。Mac 悬停仅播放符合限制的短片，详情支持手动播放原片。成品通过大小与 SHA-256 校验后导入本地素材库，可单独保存或直接设置。服务端下架不会删除本地副本。
- **iOS 在线浏览**　按手机或平板读取图库，用户可手动切换到桌面。收藏按来源和规格隔离，成品校验后交给相册或文件分享面板。与 macOS 共享源码，各自持有数据。
- **网页浏览**　首页、壁纸库、分类、专题与作品详情按地址独立渲染，首屏仅包含公开摘要、展示图和规格。收藏仅在浏览器保存，下载时按作品、设备和成品摘要重新请求附件地址，浏览器直连对象存储。
- **网页发布**　管理员在浏览器生成衍生文件，确认后通过会话鉴权逐个上传，服务端写入 R2、核对对象、提交草稿或发布记录。批量上传逐张查重和登记，批量整理按作品版本提交，单件失败不影响其他已保存作品。网页编辑保留已有的其他设备资源。
- **命令行发布**　发布工具准备完整清单，按部署配置写入 R2，使用发布令牌请求登记。相同作品再次发布会替换全部资源登记。
- **公开读取**　调用方按设备请求首页、分类、专题、搜索列表和作品详情，服务端查询可见作品并返回展示地址。线上单桶由 CDN 分发缩略图与预览图，详情为已登记的成品签发 10 分钟 R2 GET 链接，原尺寸复用母版。下架后公开接口停止签发，已发签名到期失效。预览地址仍公开。本机双桶使用开发直链。

## 接手时核对

[开发计划](../开发计划/README.md)列出未完成工作。[服务端验证记录](../知识库/服务端/2026-12-28_图库发布与R2分发.md)区分模拟桶、临时 PostgreSQL 与远程环境。切换服务环境时，按[接口示例](../API接口/README.md)核对目标设备的列表、详情、实际文件与下架行为。工程改名和旧版兼容背景见[跨端工程记录](../知识库/跨端/2026-12-28_多端工程目录迁移.md)。
