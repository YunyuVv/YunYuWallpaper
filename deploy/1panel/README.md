# 云屿壁纸 · 1Panel 部署

[首版 1.0.0](https://github.com/YunyuVv/YunYuWallpaper/actions/runs/52477003557) 提供 API 和管理后台，支持 AMD64、ARM64。当前 PostgreSQL 已建表，**无需重复执行 SQL**。迁移验收前，生产流量仍由 Worker + D1 承接。

## 1. 上传前检查

在 1Panel「文件」中将 [compose.yaml](compose.yaml) 和实际配置 `.env` 上传到 `/dockerApp/yunyu-wallpaper/`。只需这两个文件，配置项见 [.env.example](.env.example)。

- **数据库**　`DATABASE_URL` 必须使用已创建的应用账号和对应密码，模板中的 `yunyu` 只是示例。主机填 PostgreSQL 容器名，端口用 `5432`，密码中的特殊字符需 URL 编码。新库先按[数据库说明](../../apps/server/db/README.md)初始化，镜像不会自动建表。
- **网络**　同机使用 `PG_NETWORK=1panel-network`。保留 `WALLPAPER_PORT=16666`，确认宿主机的 `127.0.0.1:16666` 未被占用。
- **存储**　`R2_BUCKET` 填现有单桶，`MEDIA_BASE_URL` 填 HTTPS 预览域名。首次只读验收用 R2 只读凭据，留空 `ADMIN_PASSWORD` 和 `PUBLISH_TOKEN` 可关闭两个写入口。

## 2. 在 1Panel 终端启动

在服务器上执行。Compose 自动读取同目录的 `.env`，静默校验可避免打印密钥。

```sh
cd /dockerApp/yunyu-wallpaper &&
chmod 600 .env &&
docker network inspect 1panel-network --format '{{range .Containers}}{{println .Name}}{{end}}' &&
docker compose config --quiet &&
docker compose pull &&
docker compose up -d --wait --wait-timeout 120 &&
docker compose ps
```

## 3. 验证与排错

```sh
curl -fsS http://127.0.0.1:16666/api/v1/health
curl -fsS 'http://127.0.0.1:16666/api/v1/wallpapers?target=desktop&limit=1'
```

- 健康接口返回 `{"status":"ok"}` 只说明进程正常。空库列表返回 `{"items":[],"next_cursor":null}` 表示数据库查询成功。
- 列表报错时，先确认第 2 节的网络输出中有 PostgreSQL 容器，再查日志，核对账号、密码、库名、表权限和预览域名。

```sh
cd /dockerApp/yunyu-wallpaper &&
docker compose logs --tail=100 api
```

## 4. 接入域名与切换数据

1. 在「网站 → 反向代理」添加 API 域名。OpenResty 使用宿主机网络时代理到 `http://127.0.0.1:16666`，桥接模式则通过共享代理网络访问 API 别名的 `3000` 端口。启用 HTTPS，保留 Host、Origin 和查询串，允许 32 MiB 请求体，关闭后台与 API 缓存。
2. 暂停旧后台、CLI 写入和文件清理，备份 D1 与 PostgreSQL。共用 R2 不会同步目录。迁移业务表时保留 ID、关联和文件键，显式导入自增 ID 用 `OVERRIDING SYSTEM VALUE`，导入后校正序列。保留新库的 `admin_access`。
3. 核对行数、列表、详情、预览和签名下载。CDN 仅开放 `/thumbnails/` 和 `/previews/`。切换后只让新服务写入。网页上传需单桶读写凭据及至少 16 位的 `ADMIN_PASSWORD`，CLI 发布另需至少 32 位的 `PUBLISH_TOKEN`。修改配置后重新执行第 2、3 节，验证 `/admin` 登录与上传。

## 5. 升级与回退

[镜像工作流](../../.github/workflows/api-image.yml)在 [main 相关改动](../README.md#main-自动发布)后，分别原生构建并启动验证 AMD64、ARM64 容器。双架构索引回读成功后，`ghcr.io/yunyuvv/yunyuwallpaper-api` 提供 `sha-<完整提交号>` 和 `latest`。生产编排仍建议固定摘要，发布镜像不会改变运行中的容器。

需要数字版本时，推送 `api-vX.Y.Z` 标签或在仓库根目录手动触发，使用未发布的版本号。数字版本不会推进 `latest`。

```sh
gh workflow run api-image.yml --ref main -f version=1.0.1
gh run list --workflow api-image.yml --limit 3
```

备份数据库并记录旧 `API_IMAGE`。将工作流摘要中的多架构 `API_IMAGE` 写入服务器 `.env`，重跑第 2、3 节。数据库结构兼容时，恢复旧摘要并重跑即可回退。新库已有写入时先冻结写入、核对增量，避免直接切回旧 D1。

第二台服务器可用同一镜像摘要，需单独配置负载均衡、私网数据库地址和本机网络。两台共用同一 PostgreSQL 和一致的后台凭据，数据库只迁移一次。
