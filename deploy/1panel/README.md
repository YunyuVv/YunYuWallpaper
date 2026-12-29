# 云屿壁纸 · 1Panel 部署方案

**状态**　[首版 1.0.0](https://github.com/YunyuVv/YunYuWallpaper/actions/runs/52477003557) 已发布，尚未切换生产。现有 Worker + D1 继续服务。目标是让 1Panel 运行 Next.js API 和后台，由 PostgreSQL 统一保存目录，沿用当前 R2 单桶、CDN 路径限制及 600 秒下载签名。具体账号和域名只保存在本机 `localDocs/`。

## 推荐方案与备选

| 选择 | 首次部署与升级 | 回退 | 适用情况 |
| --- | --- | --- | --- |
| GitHub Actions 构建，GHCR 分发 | 测试一次，同一提交构建 ARM64 和 AMD64，1Panel 按版本拉取 | 改回上一镜像索引摘要，重建容器 | 正式服务、后续增加服务器 |
| 上传源码，由服务器构建 | 每台机器都要上传完整构建上下文、拉取依赖和编译 | 保留旧镜像或重新构建旧版本 | 临时调试、工作流还未就绪 |

GitHub Actions 只能打包已提交并推送的文件。首次发布前特别检查单桶改动、共享模块与新增路由是否齐全。单传 `apps/server/` 会缺少工作区清单、锁文件、媒体模块和 OpenAPI 契约。[Dockerfile](../../apps/server/Dockerfile) 以仓库根为上下文，[.dockerignore](../../.dockerignore) 控制构建输入。1.0.0 包含管理后台与 API，未包含开发中的访客首页。

## 1. 发布与核验镜像

- 在 [Publish API image](../../.github/workflows/api-image.yml) 手动选择分支并填写三段版本号，或推送形如 `api-v1.0.1` 的标签。每个版本只发布一次。与 macOS DMG 工作流分开，发布镜像后由 1Panel 选择版本，避免构建完成自动覆盖生产。
- Node 24、pnpm 10.20.0，根目录按锁文件安装，再执行 `pnpm check:server`、`pnpm test:server`。使用 [Docker Buildx](https://docs.docker.com/build/ci/github-actions/multi-platform/) 构建 `linux/amd64,linux/arm64`，在两台原生运行器分别验证容器启动、健康检查、管理页和 OpenAPI 契约，合并成一个镜像索引。镜像内由 Dockerfile 执行 `pnpm build:server`。
- 镜像名为 `ghcr.io/yunyuvv/yunyuwallpaper-api`，同时标记版本和 Git SHA。使用工作流的 `GITHUB_TOKEN`，仅构建和合并索引的任务有 `packages: write` 权限。生产记录整个多架构索引的 digest，避免依赖浮动标签或某一个架构的摘要。不同主机使用同一引用，Compose 不固定平台。
- [GHCR](https://docs.github.com/en/packages/working-with-a-github-packages-registry/working-with-the-container-registry) 首版可匿名读取。若后续改为私有包，在 1Panel 镜像仓库配置有读取权限的账号与只读令牌，先验证拉取。拉取受限时可从同一版本分别导出两种架构的离线包，标明平台、版本和校验和，按主机架构导入并填写对应本地标签。无需向构建任务提供生产数据库、R2 或服务器凭据。

在仓库根目录手动发布新版本的命令示例。与推送标签二选一，使用尚未发布的版本号。

```sh
gh workflow run api-image.yml --ref main -f version=1.0.1
gh run list --workflow api-image.yml --limit 3
```

工作流先推送两个 `build-<运行编号>-<架构>` 候选镜像，再将同一个多架构索引标记为版本号和 `sha-<完整提交号>`。发布任务从 GHCR 读回两种架构才算通过。部署时使用运行摘要中的 `API_IMAGE`，不使用候选标签。

**首版实测**　提交 [68b645f](https://github.com/YunyuVv/YunYuWallpaper/commit/68b645f5734a6d92b35906022d915a70ccb39697) 通过类型检查、18 项测试以及本机 Next.js、OpenNext 构建。GitHub 的两个容器检查与索引合并通过。匿名读取 GHCR 清单得到以下摘要，未实测目标主机网络、生产 PostgreSQL、R2 或反向代理。

```sh
docker buildx imagetools inspect ghcr.io/yunyuvv/yunyuwallpaper-api:1.0.0
API_IMAGE=ghcr.io/yunyuvv/yunyuwallpaper-api@sha256:bc80ca699cc18911e9889e58856c8185e4792ae816d7b60429e7ddbf03779997
```

## 2. 首台 1Panel 服务器

1. 在「容器」核实 PostgreSQL 容器名、容器内端口、已连接的自定义 Docker 网络，以及宿主机 16666 是否可用。现有机器为 ARM64，面板已有 PostgreSQL 和 OpenResty。不要开放公网 5432 或 16666。
2. 在「数据库 → PostgreSQL」建立独立数据库和专用用户。对空库按[数据库说明](../../apps/server/db/README.md)在同一个事务中执行 0001、0002、**PostgreSQL 版 0003**、0004。已有库先备份，仅执行缺失迁移。镜像不会建库或自动迁移，初始化 SQL 需单独从匹配提交取出。
3. 在「文件」新建独立目录，例如 `/opt/yunyu-wallpaper/`，放入 [compose.yaml](compose.yaml) 和由 [.env.example](.env.example) 复制出的 `.env`，限制文件读取权限。填入已发布的镜像、实测网络、容器内数据库 URL、CDN 的 HTTPS 根地址和单桶凭据。首次使用只读 R2 凭据，两个写入口保持空白。数据库主机用同网络的 PostgreSQL 名称，容器内的 127.0.0.1 只指向自身。
4. 「容器 → 编排」创建编排，使用服务器上的 Compose 文件及同目录环境变量。若面板按编辑器方式创建，需同时填写环境变量。以下为在 1Panel 终端的等价操作，二选一管理同一个项目。配置检查用静默模式，避免输出密钥。

```sh
cd /opt/yunyu-wallpaper
docker compose --env-file .env -f compose.yaml config --quiet &&
docker compose --env-file .env -f compose.yaml pull &&
docker compose --env-file .env -f compose.yaml up -d
docker compose --env-file .env -f compose.yaml ps
curl -fsS http://127.0.0.1:16666/api/v1/health
curl -fsS 'http://127.0.0.1:16666/api/v1/wallpapers?target=desktop&limit=1'
```

5. 健康接口只检查进程。空列表能验证数据库查询，不能证明已迁移或能下载。未完成下一节前保留原站生产流量。
6. 在「网站 → 创建网站 → 反向代理」配置新 API 域名。OpenResty 使用宿主机网络时目标为 `http://127.0.0.1:16666`。如它使用独立桥接网络，先让 API 与 OpenResty 加入同一专用代理网络，使用 API 在该网络的唯一别名和端口 3000，不要把 OpenResty 接入数据库网络。先从实际代理环境核实可达性。
7. 配置源站 HTTPS 和证书，保留原始 Host、Origin、查询串及协议，允许 32 MiB 请求体。后台和 API 禁止缓存，避免复用会话或过期签名。Cloudflare 仅为新主机添加指向源站的记录，核对路由和证书后使用严格回源验证，勿更改其他站点。CDN 继续只开放 `/thumbnails/` 和 `/previews/`。

## 3. 数据和写入口切换

1. 暂停 Worker 后台、发布工具和旧文件清理，确认没有在途写入。备份 D1、目标 PostgreSQL 和当前版本配置。共用 R2 不会同步两个数据库。
2. 将 D1 的 categories、tags、collections、wallpapers、wallpaper_assets、wallpaper_tags、collection_wallpapers、retired_assets 按依赖顺序导出和转换。目标先用隔离空库演练。显式列映射，保留原 ID、slug、关联、时间、文件键和摘要。PostgreSQL 的 identity 列显式导入需要 `OVERRIDING SYSTEM VALUE`，核对并校正五张自增表的序列。保留新库初始化的 admin_access，旧会话不迁移。不要把 D1 的建表 SQL 直接导入 PostgreSQL。
3. 比对各表行数、作品与资源关联、可见作品集合、首页、分类和专题。对同一作品按 slug 核对详情、预览和成品 SHA-256，确认签名有效期 600 秒，CDN 不能直读 originals 和 downloads。不要保存签名链接到日志。迁移工具和真实数据验收仍待执行。
4. 先在 macOS 设置里用新 HTTPS 根地址试用，不带 `/api/v1`。验证浏览、下载和导入。旧客户端或网页仍指向 Worker 时，应让旧入口的业务请求转发至同一新服务，保留同源鉴权，或协调切换客户端和网页，避免持续读取旧 D1。旧后台必须停止写入。
5. 通过验证后，1Panel 服务换为限该桶读写凭据并配置独立管理员密码，重建容器。在新域名的 `/admin` 验证登录、草稿上传与读取。无需命令行发布时保持 PUBLISH_TOKEN 为空。只允许新后台写 PostgreSQL。迁移后核查旧文件引用，再决定是否恢复清理。

## 4. 更新与回退

- 升级前记录旧镜像摘要，核对迁移兼容性并备份数据库。改 API_IMAGE 后重新拉取并创建容器，核对健康、列表和真实下载。结构兼容时可换回旧摘要，结构不兼容时需配套恢复数据库。
- 切换前失败可保留 Worker 和 D1 原服务。新库接受写入后，先冻结写入、备份并核对增量，避免直接切回过时的 D1。禁止清空共用 R2。
- 双架构镜像仅解决 CPU 兼容。两台机器同时提供服务还需配置流量分配、健康摘除、到同一 PostgreSQL 的私网连接和一致的后台凭据。跨主机无法共享本机 Docker 网络；第二台需使用自己的网络和可达的数据库地址。迁移只执行一次。
