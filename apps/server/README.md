# 云屿壁纸 · YunYu Wallpaper Server

Next.js 提供[图库 API](../../packages/api-contracts/openapi.yaml)。Cloudflare Workers 使用 D1 与 R2 绑定，Docker 使用 PostgreSQL 与 R2 S3 接口。两端按数据库类型选择[编号迁移](db/README.md)。服务启动和构建均不执行迁移。支持[管理后台](../../docs/产品设计/管理后台/README.md)和[发布命令](../../tools/publish/README.md)。

## 本地运行

从仓库根目录使用 Node.js 24、pnpm 10.20.0。仅命令行发布需 ffprobe。首次在空白本地环境执行以下命令。如已有数据，先确认并备份自己的本地 Wrangler 状态。

```sh
pnpm install --frozen-lockfile --ignore-scripts
pnpm --filter @wallpaper/server exec wrangler d1 migrations apply DB --local
# 首次创建本机开发密码，已有该文件时保留原内容
(umask 077; test -e apps/server/.env.development.local || printf 'ADMIN_PASSWORD=%s\n' "$(openssl rand -hex 24)" > apps/server/.env.development.local)
pnpm dev:server
```

后续从仓库根目录运行 `pnpm dev:server`，固定监听 `127.0.0.1:16666`。打开 [http://localhost:16666/admin](http://localhost:16666/admin)，输入 `apps/server/.env.development.local` 中的 `ADMIN_PASSWORD`。该文件只用于本机开发，不提交到 Git。密码至少 16 位，留空禁用登录。若终端已导出同名变量，优先使用终端设置。已有环境先备份，再按[升级说明](db/README.md)补齐到 0004。

默认的 `pnpm dev:server` 使用[本机 SQLite 与模拟双桶](db/README.md)，重启后继续读取 `apps/server/.wrangler/state/v3/`，无需重新建库或导入壁纸。仅在隔离测试时指定其他 `WALLPAPER_LOCAL_STATE`。不要在本地 D1 模式设置 `DATABASE_URL`。打开后台「系统设置 → API 文档」或直接访问[本机接口文档](http://localhost:16666/admin/api-docs)和 [OpenAPI](http://localhost:16666/openapi.yaml)。

Node standalone、Workers 本地预览与 Docker Compose 的宿主机端口也默认使用 16666。同一时间只启动一种默认配置。Node 可显式指定 `PORT`，Compose 可指定 `WALLPAPER_PORT`。

静态原图可在网页生成多尺寸 JPEG，或使用[离线图片工具](../../tools/image/README.md)生成清单。仅命令行发布需要 `PUBLISH_TOKEN`。也可以将令牌放到未跟踪的 `apps/server/.env.local`，在另一终端用 `node --env-file=apps/server/.env.local tools/publish/index.mjs /绝对路径/清单.json --local` 读取同一配置。发布前参阅[清单示例与覆盖规则](../../tools/publish/README.md)。如需隔离测试，迁移时传 `--persist-to /绝对路径/state`，服务和发布命令均设置 `WALLPAPER_LOCAL_STATE=/绝对路径/state/v3`。

```sh
curl -fsS http://localhost:16666/api/v1/health
curl -fsS 'http://localhost:16666/api/v1/wallpapers?target=desktop&limit=20'
curl -fsS 'http://localhost:16666/api/v1/wallpapers/summer-breeze?target=desktop'
```

[客户端接口](../../docs/API接口/README.md)支持首页、分类、专题及关键词搜索。壁纸列表默认按发布时间、作品 slug 倒序排列。公开的 `id` 仍为 slug。继续翻页时保留 `target` 及可选的 `category`、`q`、`sort`，把上页的 `next_cursor` 作为 `cursor` 传入，值为 null 时结束。客户端从详情的 `assets` 选择规格并直接访问 `url`。仅开发模式有模拟公开桶的下载路由。

## 验证与部署

| 命令 | 用途 |
| --- | --- |
| `pnpm check:server` | 生成路由类型并检查 TypeScript |
| `pnpm test:server` | 验证发布、分页、回滚、会话、上传、查重、增量分组、版本冲突和可见性 |
| `pnpm build:server` | 构建 Node.js standalone 服务 |
| `pnpm --filter @wallpaper/server start` | 启动已构建的服务，图库需要 PostgreSQL 和分发域名 |
| `pnpm build:cloudflare` | 使用 OpenNext 构建 Workers 产物 |

参考[环境变量样例](.env.example)、[Docker 配置](../../deploy/docker/README.md)和 [Workers 配置](../../deploy/cloudflare/README.md)。线上使用单桶，先限制 CDN 只允许缩略图和预览图，再启用分发域名。原图和其他成品由服务端签发 600 秒的 R2 下载链接。本地双桶保持原配置。网页与命令行的写入口分别受管理员密码和发布令牌控制。健康检查只确认服务进程存活。
