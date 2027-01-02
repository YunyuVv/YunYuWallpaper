# 壁纸图库数据库

## 版本记录

| 版本 | 日期 | SQL | 范围 |
| --- | --- | --- | --- |
| 0001 · V1 | 2026-12-28 | [0001_catalog.sql](migrations/0001_catalog.sql) | 图库、资源、分类、标签、专题与公开列表视图 |
| 0002 | 2026-12-28 | [0002_admin.sql](migrations/0002_admin.sql) | 单管理员会话摘要、有效期和登录限速，独立于图库数据 |
| 0003 | 2026-12-29 | [D1 / SQLite](migrations/0003_numeric_ids.sql) · [PostgreSQL](postgres/0003_numeric_ids.sql) | 自增主键、数字外键和公开视图，保留 slug、文件路径及会话 |
| 0004 | 2026-12-29 | [0004_image_sources.sql](migrations/0004_image_sources.sql) | 共用。登记母版键、静态图片摘要和已撤下的分发文件 |
| 0005 | 2027-01-02 | [0005_customer_support.sql](migrations/0005_customer_support.sql) | 共用。独立单行表 `customer_support` 保存 `web` 与 `macos` 开关，均默认开启 |
| 0006 | 2027-01-02 | [D1 / SQLite](migrations/0006_system_config.sql) · [PostgreSQL](postgres/0006_system_config.sql) | 建立 `system_config`，将原有两个开关迁入同一条 `customer_support` 配置 |

## 升级到 0006

0001、0002、0004 和 0005 共用 SQL。0003 和 0006 按数据库选择脚本，每个环境独立记录版本。升级前暂停写入，备份本机完整 `.wrangler/state` 或 PostgreSQL 数据库。升级后配套使用新版服务，检查作品及资源关联，再恢复写入。需要回退时还原对应备份和旧版服务。

在仓库根目录执行下列命令。Wrangler 按编号从 `migrations/` 应用本地 D1 尚未执行的迁移。

```sh
pnpm --filter @wallpaper/server exec wrangler d1 migrations apply DB --local
```

PostgreSQL 空库按以下顺序初始化。已有库只保留尚未执行的 `-f` 参数，保留 `-1` 以便在同一事务中锁表、转换和重建约束。请勿批量执行整个 `migrations/` 目录。

```sh
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -1 \
  -f apps/server/db/migrations/0001_catalog.sql \
  -f apps/server/db/migrations/0002_admin.sql \
  -f apps/server/db/postgres/0003_numeric_ids.sql \
  -f apps/server/db/migrations/0004_image_sources.sql \
  -f apps/server/db/migrations/0005_customer_support.sql \
  -f apps/server/db/postgres/0006_system_config.sql
```

## 系统配置

`config_key` 唯一标识一个配置项。`config_name`、`config_group`、`value_type`、`description`、`sort_order` 用于管理。`default_value` 和 `platform_values` 均保存 JSON 文本，服务按[字段定义](../src/lib/system-config.ts)校验。保存时同时检查并递增 `version`，时间以毫秒记录。详见[跨端配置指南](../../../docs/知识库/跨端/系统配置.md)。

0006 将 0005 中的两个开关分别写成显式覆盖，默认对象为 `{"enabled":false}`。原表 `customer_support` 保留为迁移时的快照，新旧接口都读写 `system_config`。回退时先留存最新配置，恢复配套的迁移前备份和旧服务，按需重新应用升级后的开关改动。可按键核对迁移结果。

```sql
SELECT config_key, default_value, platform_values, version
FROM system_config WHERE config_key = 'customer_support';
```

## 编号和查询

- `wallpapers`、`wallpaper_assets`、`categories`、`tags` 和 `collections` 各自生成数字主键。D1 使用 `INTEGER PRIMARY KEY AUTOINCREMENT`，PostgreSQL 使用 `BIGINT GENERATED ALWAYS AS IDENTITY`。编号只在本库本表内有意义，允许跳号。
- 迁移通过原有外键定位父记录并回填数字外键。`wallpaper_tags` 和 `collection_wallpapers` 保留联合主键，`admin_access` 保持原有固定键。
- 作品、分类、标签和专题的唯一 `slug` 供接口使用。后台显示的 `#1` 对应数据库中的 `id = 1`。例如，查看作品和它的所有分发规格可执行以下只读查询。

```sql
SELECT id, slug, title, category_id FROM wallpapers WHERE id = 1;
SELECT id, role, target, variant FROM wallpaper_assets WHERE wallpaper_id = 1 ORDER BY id;
```

## 本地持久化

在仓库根目录运行 `pnpm dev:server` 时，[开发配置](../next.config.ts)默认复用 `apps/server/.wrangler/state/v3/`，与 Wrangler 本地迁移和发布命令使用相同目录。该目录被 Git 忽略。重新克隆仓库不会带回本机作品。

- `d1/` 保存本地模拟 D1 的 SQLite 文件。作品、分类、资源元数据和管理员会话随进程重启保留，登录依然受会话过期和密码轮换影响。
- `r2/` 保存本地模拟的私有母版及公开衍生文件。数据库只记录资源键。需要备份时，先停止写入，再完整备份状态目录，单独复制 SQLite 文件无法恢复图片。
- 保持本地 D1 标识、桶名和状态目录不变。切换远程配置时保留本地配置，避免本机误用新的空库。正常启动不清库、不自动迁移。调整表结构前先备份，再按编号应用新增迁移。

只读核对本地登记内容可从仓库根目录执行以下命令。不要直接修改模拟器内部 SQLite 文件。

```sh
pnpm --filter @wallpaper/server exec wrangler d1 execute DB --local --command "SELECT id,title,status FROM wallpapers ORDER BY created_at_ms DESC LIMIT 10"
```

## 数据边界

- `categories` 与 `wallpapers` 管理主分类和作品。作品 ID 跨静态、动态和终端版本复用。来源必填，主色可在提取后补写。
- `wallpaper_assets` 只登记公开成品和衍生文件，按作品、设备、用途、规格唯一定位。数据库保存 R2 对象键。当前发布工具用作品 slug 作为稳定 ID，私有母版保存在独立桶，不进入公开资源表。文件大小用字节，时间戳和时长用毫秒，帧率用每秒帧数。
- `wallpapers.original_key` 指向当前私有母版。0004 仅登记旧键 `originals/<slug>`，不搬动文件。新图使用 `originals/<slug>/<摘要前16位>.<扩展名>`。首次写入图片时读取旧母版的桶元数据，补齐可获取的 `original_sha256`。唯一索引拦截跨作品重复，缺失元数据的历史记录需核查。旧母版继续留在私有桶。
- `retired_assets` 记录从作品撤下的公开图片键与撤下时间。重新引用后取消待清理记录。[本地清理说明](../../../tools/publish/README.md)列出预览和执行方式。
- `tags` 与 `wallpaper_tags` 用于多标签筛选。`collections` 与 `collection_wallpapers` 管理专题及专题内排序。
- `catalog_entries` 只展示分类可见、已发布、同一设备同时具备缩略图和至少一份正式成品的作品。查询列表时按 `target` 筛选，每个作品最多一行。

| 资源用途 | 媒体格式 | 计入正式成品 |
| --- | --- | --- |
| `thumbnail` 列表缩略图 | 图片 | 否 |
| `preview` 详情预览 | 图片 | 否 |
| `image` 静态壁纸 | 图片 | 是 |
| `video` 动态壁纸 | 视频 | 是 |
| `video_preview` 视频预览 | 视频 | 否 |
| `video_cover` 视频封面 | 图片 | 否 |

发布端写入前校验主色为 `#RRGGBB`、SHA-256 为 64 位小写十六进制字符串。SQL 对格式做基础检查，摘要索引用于查重，不强制全库唯一。仅视频及视频预览要求填写时长、编码和帧率。

## 后续变更

1. 保留已应用迁移，按编号新增 `0007_<变更名>.sql`，并在上表登记。
2. 修改已有列、约束或视图时，说明旧数据如何迁移及如何恢复。Wrangler 使用 `migrations/`。有方言差异时，将 PostgreSQL 对应版本放在 `postgres/` 并更新执行清单。
3. 应用前分别在临时 D1 和 PostgreSQL 验证从空库建表、从上版升级和数据约束。发布或执行迁移是独立操作。
