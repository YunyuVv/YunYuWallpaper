# Docker

在仓库根目录执行，构建上下文由 [Compose](compose.yaml) 指向仓库根，镜像入口在 [Dockerfile](../../apps/server/Dockerfile)。

```sh
docker compose -f deploy/docker/compose.yaml config
docker compose -f deploy/docker/compose.yaml up --build
```

默认只监听本机 16666 端口（容器内部仍为 3000），可通过 `WALLPAPER_PORT` 调整宿主机端口。检查 `/api/v1/health`，停止时运行 `docker compose -f deploy/docker/compose.yaml down`。

## 图库配置

Compose 从运行环境传入[配置项](../../apps/server/.env.example)。使用已有 PostgreSQL 实例，在新库按[数据库说明](../../apps/server/db/README.md)依次执行共用的 0001、0002、[PostgreSQL 版 0003](../../apps/server/db/postgres/0003_numeric_ids.sql) 和[共用的 0004](../../apps/server/db/migrations/0004_image_sources.sql)，已有库备份后只在事务内执行缺少的迁移，以容器可达的地址设置 `DATABASE_URL`。Compose 不创建数据库，启动时不运行迁移。

`MEDIA_BASE_URL` 只绑定 R2 公开桶。仅命令行发布时设置 `PUBLISH_TOKEN`，服务只需两个桶的读取权限，独立写入凭据交给[发布工具](../../tools/publish/README.md)。启用网页上传时设置独立的 `ADMIN_PASSWORD`（至少 16 位随机密码），服务需要两个桶的读写权限。生产反向代理应提供 HTTPS，保留浏览器使用的 Host（含非默认端口）与 Origin，允许 32 MiB 请求体。
