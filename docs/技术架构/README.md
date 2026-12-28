# 技术架构

[macOS 客户端](macOS/README.md)使用 SwiftData 保存本地素材、相册和规则。[图库服务](服务端/README.md)使用独立数据库保存发布目录。两个库没有自动同步，客户端切换本地壁纸不依赖图库服务。

| 环节 | 运行位置 | 数据与职责 |
| --- | --- | --- |
| 浏览与播放 | macOS | 本地文件、SwiftData、系统图片壁纸和逐屏视频播放 |
| 内容生产 | 本地工作区 | [候选和成品](../../壁纸素材/README.md)独立存放，应用与服务镜像不打包整个素材目录 |
| 检查与上传 | [发布命令](../../tools/publish/README.md) | 本地读取媒体元数据和摘要，分别上传私有母版和公开成品 |
| 图库读写 | [Next.js](../../apps/server/README.md) | Workers 配 D1，Node 容器配 PostgreSQL，共用 [V1 SQL](../../apps/server/db/README.md) |
| 文件分发 | R2 公开桶 | [API](../API接口/README.md)返回成品 URL，客户端按需直连下载 |

目录迁移、产品名与兼容标识见[跨端工程记录](../知识库/跨端/2026-12-28_多端工程目录迁移.md)。
