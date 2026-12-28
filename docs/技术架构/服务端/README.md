# 图库服务的读写流程

## 写入一件作品

[发布工具](../../../tools/publish/index.mjs)和服务端共用[清单约束](../../../apps/server/src/lib/manifest.ts)。私有桶母版按 `originals/<slug>` 定位，公开资源键包含目标设备、用途、规格和内容摘要。相同 slug 的母版摘要不同会停止上传。

[发布接口](../../../apps/server/src/app/api/v1/admin/wallpapers/route.ts)先鉴权，再核对两类对象的大小、类型和上传时记录的摘要。[数据库适配层](../../../apps/server/src/lib/database.ts)通过 D1 批处理或 PostgreSQL 事务写入完整清单。失败时数据库回滚，已经上传的对象仍在桶里，可供重试复用。

## 查询与下载

[图库查询](../../../apps/server/src/lib/catalog.ts)使用 [catalog_entries 视图](../../../apps/server/db/migrations/0001_catalog.sql)。一件作品出现在指定设备列表中，需要分类可见、作品已发布，并且同一设备拥有缩略图和至少一份正式成品。跨设备的文件不能拼成一条有效记录。

服务端以 `MEDIA_BASE_URL` 和公开对象键生成地址。私有母版不进入详情。公开文件可能在登记完成前已能通过直链访问，撤下登记也不会撤销已发出的直链。仅本地开发模式提供模拟桶读取路由。

[接口契约](../../../packages/api-contracts/openapi.yaml) · [部署配置](../../部署运维/README.md) · [验证与限制](../../知识库/服务端/2026-12-28_图库发布与R2分发.md)
