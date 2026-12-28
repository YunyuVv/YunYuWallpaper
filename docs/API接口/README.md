# 多端接口

[OpenAPI](../../packages/api-contracts/openapi.yaml) 是各端共享的接口定义，接口实现位于 [Next.js Route Handlers](../../apps/server/src/app/api/v1/)。新增接口时同步更新契约和示例，示例仅使用脱敏数据。

当前 `GET /api/v1/health` 用于进程存活检查，不代表数据库、对象存储或其他上游服务可用。
