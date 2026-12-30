# yunyu-wallpaper-admin 使用手册

用于让有仓库访问权限的 Agent 或开发者管理云屿图库。项目级 [Skill](../../.agents/skills/yunyu-wallpaper-admin/SKILL.md) 保存操作规范，[CLI](../../tools/admin/index.mjs) 从仓库根目录直接运行，无需全局安装、MCP 或常驻进程。没有 Skill 自动发现能力的工具可以直接阅读上述文件。

## 接手与首次使用

安装项目锁定的依赖，使用 Node.js 24、pnpm 10.20.0。只在转码上传图片时需要本机 FFmpeg、ffprobe。查询和编辑不依赖这两个程序。

```sh
pnpm -s yunyu-wallpaper-admin --help
pnpm -s admin stats
pnpm -s admin wallpaper list --status draft --page 1
```

两个命令名指向同一入口。`-s` 关闭 pnpm 的脚本提示，便于解析 JSON。先核对 `env`、`origin`、`scopes` 和作品数量。命令返回 `mode`、`results`，失败时有错误信息和非零退出码。

### 环境和凭据

| 位置 | 配置 |
| --- | --- |
| 服务端 | 每个环境独立设置 `AGENT_ADMIN_TOKEN`，使用 32 至 256 个可见 ASCII 字符的随机令牌。不能与网页密码或 `PUBLISH_TOKEN` 相同。未配置时入口关闭。权限由 `AGENT_ADMIN_SCOPES` 控制 |
| 本机 | 按[开发指南](../../apps/server/README.md)启动已初始化的数据库和服务。将本机令牌放进 Git 忽略的 `apps/server/.env.development.local`，CLI 优先读取进程中的 `AGENT_ADMIN_TOKEN`，其次读取上述文件。默认地址为 `http://127.0.0.1:16666`，可通过 `YUNYU_ADMIN_LOCAL_URL` 指定其他回环 HTTP 根地址 |
| 正式服务 | 先部署支持 Agent 的版本。Workers 使用两个独立 Worker Secrets 保存令牌和权限。Docker / 1Panel 通过运行环境注入同名变量。上传通过 Worker 的 R2 绑定或容器自己的写权限完成。部署用的 GitHub 令牌不能用于操作图库 |
| 正式 CLI | 每次显式添加 `--env prod`。设置 `YUNYU_ADMIN_PROD_URL` 为受信任的 HTTPS 根地址。令牌通过 `YUNYU_ADMIN_PROD_TOKEN` 注入，或在 macOS 钥匙串创建通用密码，服务名为 `yunyu-wallpaper-admin`，账户为规范化 HTTPS 根地址（不带尾斜杠）。禁止将凭据写进命令参数、仓库、聊天或日志 |

新环境先通过凭据管理工具生成独立的 32 字节随机值并保存为十六进制。只有在服务端与 CLI 都配置好同一环境的值后才能访问。CLI 不跟随重定向，不回退到另一环境。轮换令牌会使旧凭据失效。本版每个环境只有一个令牌，同环境多个 Agent 共用该令牌的权限，无法区分操作人。

```sh
# 只读核实正式环境。替换为实际业务主域名，不使用 CDN 地址。
export YUNYU_ADMIN_PROD_URL=https://gallery.example.com
pnpm -s admin stats --env prod
```

若当前 Mac 已有受信任的本机生产配置和对应钥匙串条目，新终端或新 Agent 可从仓库根目录执行以下只读检查。先核对配置中的主域名。命令只设置本次调用的目标地址，令牌由 CLI 按该地址从钥匙串取用。每次正式操作仍要带 `--env prod`。

```sh
YUNYU_ADMIN_PROD_URL="$(jq -er '.routes[0] | select(.custom_domain == true) | "https://" + .pattern' localDocs/wrangler.production.json)" \
  pnpm -s admin stats --env prod
```

新机器不会随 Git 获得本机配置和令牌。无钥匙串条目时先通过授权渠道配置，不借用管理员密码或部署凭据。若刚启用后短暂返回 503，先核实 Worker 流量版本及密钥名称，等配置生效后再试只读查询，不重复创建令牌。

### 权限

所有请求都需要 `wallpaper:read`。未设置权限时只有读取权限。多项以英文逗号或空格分隔，未知权限导致拒绝服务。无需删除权限的常用配置如下。

```dotenv
AGENT_ADMIN_SCOPES=wallpaper:read,wallpaper:write,wallpaper:publish,group:write
```

| 权限 | 授权范围 |
| --- | --- |
| `wallpaper:read` | 查询作品、分组、统计、规格和查重。没有数据库浏览及签名下载能力 |
| `wallpaper:write` | 上传文件、创建草稿、编辑、整理、追加设备版本和替换。修改已上架作品还需发布权限 |
| `wallpaper:publish` | 上下架。直接创建已发布作品还需写权限 |
| `group:write` | 创建和编辑分类、标签、专题。调整可见性会影响前台展示 |
| `wallpaper:delete` | 删除未上架的纯静态作品。移除未使用的分组还需分组写权限。默认关闭 |

## 操作示例

写命令默认预演，也可显式传 `--dry-run`。预演会查询目标环境、校验输入、执行只读查重，必要时在临时目录生成规格。不会上传文件或写数据库，也不保证稍后提交一定成功。执行前核对用户授权及目标，再对同一命令追加 `--apply`。替换、删除、覆盖分组还需要 `--confirm <目标 slug>`。

### 查询和整理

```sh
pnpm -s admin category list
pnpm -s admin tag list
pnpm -s admin collection list
pnpm -s admin wallpaper list --q '#1'
pnpm -s admin wallpaper list --q 夏天 --category anime --target desktop --type image
pnpm -s admin wallpaper show summer-breeze
pnpm -s admin wallpaper edit summer-breeze --title 风吹过夏天 --description 夏日的风
pnpm -s admin wallpaper organize summer-breeze --category anime --tags wind,summer --collection summer-days
pnpm -s admin wallpaper publish summer-breeze
pnpm -s admin wallpaper archive summer-breeze
```

`list` 每页 24 条，`--q` 按标题搜索，`#数字` 精确查编号。写入使用作品 slug。`organize` 可更换分类，只追加标签与专题。整理、上架和下架支持逗号分隔的多个作品 slug。批量按顺序提交，第一次失败即停止，之前成功的项不会回滚。网络中断、409 或回查不一致时先重新查询，不直接重复执行。

### 上传和替换

```sh
pnpm -s admin wallpaper upload "./成品/夏天.png" --category anime --slug summer-breeze --title 风吹过夏天
pnpm -s admin wallpaper upload "./成品" --category nature --status draft --source original --dry-run
pnpm -s admin wallpaper replace summer-breeze "./成品/夏天新版.png" --confirm summer-breeze
pnpm -s admin wallpaper delete summer-breeze --confirm summer-breeze
```

- 支持 PNG、JPEG、WebP、AVIF、HEIC 静态图。目录只处理第一层的普通非隐藏图片，跳过链接。先核对目录中都是要上传的成品。默认 `desktop`、`ai`、`draft`。批量时按文件名取标题，按母版摘要生成标识。分类、标签和专题必须已存在。
- 上传前检查完整 SHA-256，命中已有母版或批内重复时报告 `skipped`。复用[图片处理](../../tools/image/README.md)生成缩略图、预览图、壁纸规格和主色，按服务端返回的单桶模式决定是否复用原图。单文件最多 32 MiB。服务端收到文件后校验对象并登记清单。临时文件自动清理，原图保留。
- 上传对象与登记作品是两个阶段。失败后可能留下已上传对象，重试会检查对象摘要。草稿不出现在公开列表，但已上传的公开预览文件可能通过直链访问。
- 替换只支持单设备纯图片，沿用原状态、标题、分类、标签及专题。删除仅限草稿或已下架纯图片，仍保留私有母版。CLI 不执行物理清桶。

### 为已有作品添加设备版本

同一作品按设备提供不同构图。先按 slug 查全量规格，再为缺少的设备准备一张静态图。下例在本机操作，正式环境须先核对服务版本及权限，并为每条命令加 `--env prod`。

```sh
pnpm -s admin wallpaper show summer-breeze
pnpm -s admin wallpaper add-target summer-breeze "./成品/手机.png" --target phone
pnpm -s admin wallpaper add-target summer-breeze "./成品/手机.png" --target phone --apply
pnpm -s admin wallpaper show summer-breeze
```

- 设备必填，`phone` 对应手机，`tablet` 对应 iPad 等平板，`desktop` 对应桌面。命令一次只收一张图片，不自动裁切。为下一台设备追加时重新预演。
- 原作品保持草稿、已下架或已发布状态。已发布作品的新增版本会随作品公开，执行前确认授权范围并核对 `wallpaper:publish` 权限。不能在此次命令中传标题、分类或状态。
- 设备已存在时停止，不覆盖。提交时使用当前版本，提交后核对作品编号、状态、新旧规格和摘要。409 或网络中断先执行 `show` 回查。成功后可按设备查询公开详情。完整清单重发会替换所有资源，不能用于单独追加。

### 分类、标签和专题

```sh
pnpm -s admin category create nature --name 自然 --order 10
pnpm -s admin tag create wind --name 风
pnpm -s admin collection create summer-days --name 夏日 --description 盛夏时光
pnpm -s admin collection edit summer-days --visible false --confirm summer-days
pnpm -s admin tag delete wind --confirm wind
```

新增使用 `createOnly` 防止同名标识覆盖。编辑只改变指定内容，分组没有作品的版本戳，提交前核对最新分组。仍被引用的分组不能删除。

## API 与故障处理

见 [OpenAPI 3.1](../../packages/api-contracts/openapi.yaml) 和[后台命令字段](README.md)。全部请求使用 `Authorization: Bearer <独立令牌>`，不接受 Cookie。下面的路径均相对环境根地址。

| 接口 | 约定 |
| --- | --- |
| `GET /api/v1/agent/library` | 支持 `id` 精确查找及 `q/status/type/target/category/page`。返回作品、分组、统计、匹配数、页数、权限和单桶模式，省略访问链接 |
| `POST /api/v1/agent/library` | 提交 JSON。支持 `checkImages/create/edit/addTarget/replace/organize/changeStatus/delete/saveGroup/removeGroup`。修改作品需当前的 `db_id` 和 `updated_at_ms`，其中 `edit`、`changeStatus` 包在 `version` 中，其余放顶层。编辑、替换不可改状态 |
| `PUT /api/v1/agent/upload` | 请求体为文件字节，`Content-Type` 和 `Content-Length` 与实际文件一致。头 `X-Yunyu-File` 为含 `id` 和 `meta` 的 JSON。母版使用 File，成品使用 Asset 加 target |

401 检查令牌是否匹配，403 核对权限，404 检查服务版本、路径和作品，409 回查版本、重复摘要或引用关系，413 检查文件大小，503 检查服务端是否配置令牌和正确权限。CLI 的预演及确认参数用于操作防错，直接调用 API 仍受服务端权限、状态及版本校验约束。

## 开发验证

在根目录运行 `pnpm test:server`、`node --test tools/admin/admin.test.mjs`。联调写入选择临时 D1 与模拟桶，使用独立端口和随机测试令牌。确保默认预演不产生新作品、重复摘要不重复登记、未授权和过期版本被拒绝。交接记录见[图库发布与 R2 分发](../知识库/服务端/2026-12-28_图库发布与R2分发.md#agent-后台管理)。
