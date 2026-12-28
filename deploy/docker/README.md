# Docker

在仓库根目录执行，构建上下文由 [Compose](compose.yaml) 指向仓库根，镜像入口在 [Dockerfile](../../apps/server/Dockerfile)。

```sh
docker compose -f deploy/docker/compose.yaml config
docker compose -f deploy/docker/compose.yaml up --build
```

默认只监听本机 3000 端口，可通过 `WALLPAPER_PORT` 调整宿主机端口。检查 `/api/v1/health`，停止时运行 `docker compose -f deploy/docker/compose.yaml down`。

## 图库配置

Compose 从运行环境传入[配置项](../../apps/server/.env.example)。使用已有 PostgreSQL 实例，在新库单独应用 [V1 SQL](../../apps/server/db/migrations/0001_catalog.sql)，以容器可达的地址设置 `DATABASE_URL`。Compose 不创建数据库，启动时不运行迁移。

`MEDIA_BASE_URL` 只绑定 R2 公开桶。启用发布时设置 `PUBLISH_TOKEN` 和两个桶的只读凭据，写入密钥仅交给[发布工具](../../tools/publish/README.md)。不设置令牌时仍可查询已发布作品。
