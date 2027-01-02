# Docker

在仓库根目录执行，构建上下文由 [Compose](compose.yaml) 指向仓库根，镜像入口在 [Dockerfile](../../apps/server/Dockerfile)。

```sh
docker compose -f deploy/docker/compose.yaml config --quiet
docker compose -f deploy/docker/compose.yaml up --build
```

默认只监听本机 16666 端口（容器内部仍为 3000），可通过 `WALLPAPER_PORT` 调整宿主机端口。检查 `/api/v1/health`，停止时运行 `docker compose -f deploy/docker/compose.yaml down`。

## 图库配置

Compose 从运行环境传入[配置项](../../apps/server/.env.example)。使用已有 PostgreSQL 实例，在新库按[数据库说明](../../apps/server/db/README.md)依次执行共用的 0001、0002、[PostgreSQL 版 0003](../../apps/server/db/postgres/0003_numeric_ids.sql)、[共用的 0004](../../apps/server/db/migrations/0004_image_sources.sql)、[0005](../../apps/server/db/migrations/0005_customer_support.sql) 和 [PostgreSQL 版 0006](../../apps/server/db/postgres/0006_system_config.sql)，已有库备份后只在事务内执行缺少的迁移，以容器可达的地址设置 `DATABASE_URL`。Compose 不创建数据库，启动时不运行迁移。

线上单桶模式设置 `R2_BUCKET`，`MEDIA_BASE_URL` 指向已限制访问路径的 HTTPS 预览域名，成品使用 600 秒 R2 签名链接。未设置单桶时才使用两个旧桶变量。仅查询和签名时配置只读凭据。使用网页上传时配置独立的 `ADMIN_PASSWORD`（至少 16 位随机密码）和目标桶读写权限。CLI 发布另配 `PUBLISH_TOKEN`。使用正式镜像见 [1Panel 部署](../1panel/README.md)。生产反向代理应提供 HTTPS，保留浏览器使用的 Host（含非默认端口）与 Origin，允许 32 MiB 请求体。
