# 图库 API

启动本机服务后可从管理后台「系统设置 → API 文档」进入[在线说明](http://localhost:16666/admin/api-docs)，或直接读取 [OpenAPI YAML](http://localhost:16666/openapi.yaml)。文档只展示示例与公开查询入口，不自动执行写操作。

[OpenAPI 契约](../../packages/api-contracts/openapi.yaml)定义各端共享的字段、参数和错误响应。[Next.js 路由](../../apps/server/src/app/api/v1/)负责处理请求。新增或修改接口时同步更新契约与脱敏示例。

| 方法和路径 | 用途 | 调用条件 |
| --- | --- | --- |
| `GET /api/v1/health` | 服务进程存活检查 | 不检查数据库或 R2 连通性 |
| `GET /api/v1/config?platform=web` | 仅返回该平台可公开的生效值，如 `{"customer_support":{"enabled":true}}`，无适用项返回 `{}` | 必须传一个 `web`、`macos`、`windows`、`ios` 或 `android`。无需登录，无缓存，平台错误返回 400 |
| `GET /api/v1/support` | 返回在线客服开关，例如 `{"web":true,"macos":false}` | 无需登录，无缓存。读取失败返回 503 |
| `GET /api/v1/home` | 聚合首页精选、最新、分类与专题 | 只传 `target` |
| `GET /api/v1/categories` | 分类、封面和作品数量 | 必传 `target`，可选 `limit`、`cursor` |
| `GET /api/v1/collections` | 专题、简介、封面和作品数量 | 必传 `target`，可选 `limit`、`cursor` |
| `GET /api/v1/collections/{id}` | 专题信息和分页作品 | 专题 slug 和 `target` 必填，可选 `limit`、`cursor` |
| `GET /api/v1/wallpapers` | 分页查询可用作品 | 必传 `target`，可选 `category`、`q`、`sort`、`limit`、`cursor` |
| `GET /api/v1/wallpapers/{id}` | 返回当前设备的公开资源和摘要 | 传列表返回的 `id` 与相同的 `target` |
| `GET /api/v1/wallpapers/{id}/download` | 按成品摘要生成浏览器保存链接 | 必传 `target` 和该设备成品的 `sha256` |
| `GET/POST /api/v1/agent/library` | 查询、查重、管理作品与分组 | [Agent 独立令牌与操作权限](Agent后台管理.md) |
| `PUT /api/v1/agent/upload` | 每次校验并上传一个文件 | Agent 读取和写入权限，单份最大 32 MiB |
| `POST /api/v1/admin/wallpapers` | 核验已上传的对象并发布完整清单 | 可信发布端使用 Bearer 令牌，客户端不持有该令牌 |

设备参数可取 `desktop`、`phone` 或 `tablet`。列表默认每页 20 条，最多 50 条。将 `next_cursor` 作为下一页的 `cursor`，保持设备、筛选和排序不变，直到返回 `null`。更换条件时从第一页开始，游标不要跨接口混用。

## 发现、分类与专题

- 首页返回 `featured` 作品数组，以及 `latest`、`categories`、`collections` 三个含 `items` 和 `next_cursor` 的分页对象。首批分别为最多 6 件精选、12 件最新、12 个分类和 8 个专题。继续浏览时请求各自的列表接口，精选完整列表使用 `/api/v1/collections/featured`。
- 分类和专题只展示当前设备有公开作品的可见分组。返回 `id`、`slug`、`name`、`count`、`cover_url`，专题另有 `description`。分组按排序值、slug 升序排列。分类使用最新作品缩略图，专题使用排序首件作品缩略图。
- 专题详情返回 `collection`、`items`、`next_cursor`。专题内先按关联排序值升序，值相同时按发布时间和作品 slug 倒序。隐藏、空或不存在的专题返回 404。未设置精选时首页的 `featured` 是空数组。
- 壁纸列表的 `q` 匹配标题、作品 slug、分类名和标签名，可与分类 slug 组合。首尾去空白后长度为 1 至 80，百分号和下划线按字面搜索。默认 `sort=latest` 按发布时间和作品 slug 倒序，`sort=oldest` 为升序。
- 分组与作品 ID 均使用各自的 slug。接口仅返回公开摘要，进入作品详情后再取各分辨率下载地址。

```sh
curl -fsS 'http://localhost:16666/api/v1/home?target=desktop'
curl -fsS 'http://localhost:16666/api/v1/categories?target=desktop'
curl -fsS 'http://localhost:16666/api/v1/collections?target=desktop'
curl -fsSG 'http://localhost:16666/api/v1/wallpapers' --data target=desktop --data-urlencode 'q=风' --data sort=oldest
```

## 从列表到下载

按[本地运行说明](../../apps/server/README.md)启动服务并初始化图库。下例假定已发布示例作品 `summer-breeze`，新空库的列表为 `items: []`，查询不存在或对当前设备不可见的作品会返回 404。

```sh
curl -fsS 'http://localhost:16666/api/v1/wallpapers?target=desktop&limit=10'
curl -fsS 'http://localhost:16666/api/v1/wallpapers/summer-breeze?target=desktop'
```

用 `thumbnail_url` 展示列表，再从详情的 `assets` 中选择 `image` 或 `video`，按 `url` 下载并用 `sha256` 核对内容。封面和预览只用于展示。线上单桶的 image、video 返回签发后 600 秒有效的 GET 地址。保留完整查询串，过期后刷新详情并核对所选规格的摘要。不要记录或长期保存签名链接。发布与替换规则见[发布工具](../../tools/publish/README.md)。

浏览器点击下载时请求 `GET /api/v1/wallpapers/{id}/download?target=desktop&sha256=<成品摘要>`，得到 `url` 和 `filename`。摘要为 64 位小写十六进制。单桶签名有效期 600 秒，包含附件响应头，浏览器直接向 R2 发起 GET。本机模拟桶使用开发直链。参数非法返回 400，作品不可见、设备不符或没有匹配的成品返回 404，服务配置异常返回 503。

## 网页管理专用接口

[管理页面](../产品设计/管理后台/README.md)使用同源 Cookie，与多端 OpenAPI 和 CLI 令牌隔离。字段以[管理命令与查询类型](../../apps/server/src/lib/admin.ts)和[上传描述](../../apps/server/src/lib/upload.ts)为准。所有写操作要求匹配的 Origin、Host 和 `X-Yunyu-Admin: 1`，响应不缓存。

| 路径 | 内容 |
| --- | --- |
| `POST /admin/api/session` | JSON 提交 `password`，成功设置 HttpOnly、SameSite=Strict Cookie，生产模式加 Secure。会话 8 小时，同一时间一个有效会话，5 分钟最多尝试 10 次 |
| `DELETE /admin/api/session` | 撤销当前会话并清除 Cookie |
| `GET /admin/api/config` | 返回 `items`，包含已注册配置的基本信息、默认值、平台覆盖、适用平台、校验定义和版本 |
| `POST /admin/api/config` | 只接收 `config_key`、`version`、`default_value`、`platform_values`，成功返回更新后的配置。值错误返回 400，未注册返回 404，版本冲突返回 409 和 `CONFIG_CONFLICT`。见[示例](../知识库/跨端/系统配置.md) |
| `POST /admin/api/support` | 同源管理员一次修改一个平台，例如 `{"platform":"macos","enabled":true}`。只接受 `web`、`macos` 和布尔值，返回最新的两个开关 |
| `GET /admin/api/database` | 只读浏览当前库。可选 `table`（默认 wallpapers）、`page`（从 1 开始）、`size`（20、50、100，默认 20）。返回 `tables`、`table`、`columns`、`rows`、`total`、`page`、`pages` 和 `size`。越界页回到末页，空表保留列名。未登录返回 401，表不存在返回 404 |
| `GET /admin/api/library` | 可选 `q`、`status`、`category`、`type`（image 或 video）、`target`（desktop、phone、tablet）、`page`。类型和设备须命中同一成品。每页 24 件，按 `updated_at_ms` 倒序，返回作品、分组、全库状态计数、匹配数及页数 |
| `PUT /admin/api/upload` | 二进制文件，`X-Yunyu-File` 为包含 `id`、`meta` 的 JSON。服务端根据文件或分发规格选择存储位置和对象键，文件长度与摘要必须一致 |
| `POST /admin/api/library` | `action` 支持 `create`、`edit`、`addTarget`、`addVideoPreview`、`replace`、`delete`、`changeStatus`、`saveGroup`、`removeGroup`、`checkImages`、`organize`，处理作品、分组、查重与增量整理 |

仅在网页登录后可给旧桌面视频补片。先用 `PUT /admin/api/upload` 上传短片，再向 `POST /admin/api/library` 发送 `action` 为 `addVideoPreview` 的对象，包含 `id`、`db_id`、`updated_at_ms`、当前桌面成品的 `video_sha256` 和单个 `preview` 规格。要求为 `desktop/video_preview/p720`、H.264 MP4、最长 6100 毫秒、最大 2 MiB、长短边分别不超过 1280 和 720。成功返回 `id` 和 `asset_count`。版本过期、原片不匹配、短片已存在或存储核验失败返回 409。Agent 接口不接受此操作。

追加设备版本时，先沿用作品 slug 上传新设备的原件和静态规格，再向 `POST /admin/api/library` 或 `POST /api/v1/agent/library` 提交 `action: "addTarget"`。必传顶层字段 `id`（作品 slug）、`db_id`、`updated_at_ms`、`target`、`original`（File）和 `assets`（带 target 的 Asset 数组）。只接受该设备的一张 thumbnail、至少一张 image 和可选 preview。规格不可重复，追加后整件作品最多 40 项。不传作品资料、分组或状态。返回 `id`、`target`、当前 `status` 和新增的 `asset_count`。设备已存在、版本过期或文件核验失败返回 409。已上架作品追加后新设备立即沿用原有可见性。详见[增量命令](Agent后台管理.md#为已有作品添加设备版本)。

静态图片上传时以私有母版完整 SHA-256 查重，跨作品重复返回 409。单设备纯图片作品替换时先用原 slug 上传文件，再向管理列表提交与 `create` 同结构的完整清单，改用 `action: "replace"` 并附带列表中的 `db_id` 和 `updated_at_ms`。保留当前设备，状态可为草稿、已发布或已下架。删除只允许草稿或已下架的静态作品，提交 `{"action":"delete","id":"green-hills","db_id":2,"updated_at_ms":1234567890000}`，实际值取最新管理列表。版本过期时刷新再操作。私有母版保留，撤下的文件不会立即失效。

批量管理由网页按作品逐项提交，复用相同的登录、同源校验和错误响应规则。单项失败不会回滚其他已提交的作品。

- `{"action":"checkImages","hashes":["<64 位小写十六进制 SHA-256>"]}` 每次接收 1–80 个母版摘要，返回 `matches` 数组，每条包含 `sha256`、作品 `id` 和 `title`。预检只查已有摘要索引。上传和登记仍会检查旧母版及并发冲突，命中已有图片时可返回 409 和 `code: duplicate_image`。
- `{"action":"organize","id":"summer-breeze","db_id":1,"updated_at_ms":1798477144156,"category":"anime","tags":["wind"],"collections":[]}` 使用当前版本，分类可省略，标签和专题数组必传且只追加，合并后各最多 20 个。至少提供一项改动，作品版本失效或关联不可用返回 409。
- 批量上下架在 `changeStatus` 中额外传入 `"version":{"db_id":1,"updated_at_ms":1798477144156}`，数值来自当前管理列表。

快捷发布示例为 `{"action":"changeStatus","id":"summer-breeze","status":"published"}`。只有草稿或已下架作品且分类可见时才可发布。下架将状态改为 `archived`，仅接受已发布作品。操作冲突返回 409，刷新后检查作品和分类。快捷操作保留标签、专题和文件。

公开接口的作品 `id` 与详情地址沿用 slug。管理列表中的作品和分组另有数字编号 `db_id`。查询 `GET /admin/api/library?q=%231` 精确匹配作品 `#1`，普通数字按标题搜索。管理写入的 `id`、分类、标签和专题引用继续传 slug。

例如，保存分类可提交 `{"action":"saveGroup","kind":"categories","id":"nature","name":"自然","visible":true,"order":0}`。默认同 ID 会更新原分组。新建可设置 `createOnly: true` 防止覆盖已有分组，重复时返回 409。专题标识 `featured` 供首页精选使用。未登录返回 401，来源校验失败返回 403，内容冲突返回 409，超过上传上限返回 413，触发登录限速返回 429。

### 网页上传并登记一张图片

1. 同源页面先登录，查询 `GET /admin/api/library` 获取分类和 `singleBucket`。单桶中与母版相同的成品仍需登记，但可跳过重复上传。已有分类用其 slug，避免重复新建。管理会话与发布工具使用的 Bearer 令牌相互独立。
2. 为本次作品生成唯一的 `slug`。母版、缩略图、预览图和正式壁纸分别调用 `PUT /admin/api/upload`。请求体为文件原始字节。按文件设置 `Content-Type`，并通过 `X-Yunyu-File` 发送序列化的 `{id, meta}`。其中 `id` 为作品 slug，母版 meta 对应 OpenAPI 的 File，公开资源 meta 对应 Asset 加 target。
3. 全部上传成功后调用 `POST /admin/api/library`，使用 `action: create` 和完整清单。可选 `draft` 或 `published`。新建不会覆盖已有作品。下方为浏览器同源调用示例，传入的 `item` 使用发布接口清单结构，`files` 按母版、各分发规格的顺序排列。

```js
// 仅在已登录的管理页面调用。文件元数据须提前按实际内容计算。
async function addWallpaper(item, files, status = "draft") {
  const metadata = [item.original, ...item.assets]
  if (files.length !== metadata.length) throw new Error("文件和规格数量不符")
  for (const [index, meta] of metadata.entries()) {
    const result = await fetch("/admin/api/upload", {
      method: "PUT",
      headers: {
        "X-Yunyu-Admin": "1", "Content-Type": meta.mime_type,
        "X-Yunyu-File": JSON.stringify({ id: item.slug, meta })
      },
      body: files[index]
    })
    if (!result.ok) throw new Error((await result.json()).error)
  }
  const result = await fetch("/admin/api/library", {
    method: "POST",
    headers: { "X-Yunyu-Admin": "1", "Content-Type": "application/json" },
    body: JSON.stringify({ action: "create", item, status, tags: [], collections: [] })
  })
  const data = await result.json()
  if (!result.ok) throw new Error(data.error)
  return data
}
```

清单示例见[在线文档](http://localhost:16666/admin/api-docs)。草稿会写入分发文件，公开预览直链不随作品下架失效，已签发的成品链接到期失效。只需批量发布预制文件时可直接使用[发布工具](../../tools/publish/README.md)，同一 slug 会整体替换已有资源登记。
