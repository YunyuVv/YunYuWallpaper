# 图库服务、访客网站与管理后台

访客网站、管理页面和 API 共用 [apps/server](../../../apps/server/) 一个 Next.js 工程。先按[服务端说明](../../../apps/server/README.md)启动本地环境。修改前确认请求来自网页、发布工具还是公开客户端，三个入口的权限和写入范围不同。

## 技术栈与目录

[发布流程](../../../deploy/README.md#main-自动发布)按路径选择独立的 [OpenNext 部署](../../../.github/workflows/worker.yml)和 [GHCR 镜像构建](../../../.github/workflows/api-image.yml)。两边共用服务端类型检查和测试。生产 Worker 使用 GitHub 环境密钥，镜像构建不读取生产绑定，运行时再按部署环境注入连接配置。

[依赖清单](../../../apps/server/package.json)使用 Next.js 16 App Router、React 19、TypeScript 5 和 Zod 4。后台用原生 CSS 和 Lucide 图标。TypeScript 的 `@/` 指向 [src/](../../../apps/server/tsconfig.json)。下表路径相对 `apps/server/`。

| 位置 | 维护内容 |
| --- | --- |
| [src/app/(web)/](../../../apps/server/src/app/%28web%29/) | 各目录的 `page.tsx` 提供[独立页面](../../产品设计/README.md#访客网站)，`server.ts` 查询首屏和元数据，`routes.ts` 规范地址，`browse.tsx` 暂存翻图来源，`gallery.tsx` 管理导航、列表与收藏，`stage.tsx` 负责预览与规格，`catalog.ts` 封装浏览器请求，`gallery.module.css` 控制响应式布局 |
| [device-preview.tsx](../../../apps/server/src/app/%28web%29/device-preview.tsx) | 作品详情使用的设备选择与屏幕布局。[设备样式](../../../apps/server/src/app/%28web%29/device-preview.module.css)控制机身和面板， [device-motion.ts](../../../apps/server/src/app/%28web%29/device-motion.ts)计算比例、管理 Web Animations 动画。见[专项检查](../../../apps/server/tests/device-motion.test.mjs) |
| [src/app/admin/page.tsx](../../../apps/server/src/app/admin/page.tsx) | 登录、分区导航、概览、查询状态、分组和设置。[shared.tsx](../../../apps/server/src/app/admin/shared.tsx) 管理页面请求、弹窗和浏览器偏好，[admin.css](../../../apps/server/src/app/admin/admin.css) 管理样式 |
| [src/app/admin/studio/](../../../apps/server/src/app/admin/studio/) | [入口](../../../apps/server/src/app/admin/studio/page.tsx)在服务端校验现有管理会话。[选片界面](../../../apps/server/src/app/admin/studio/studio.tsx)使用[参数与画幅](../../../apps/server/src/app/admin/studio/model.ts)、[绘图引擎](../../../apps/server/src/app/admin/studio/engine.ts)和[文件导出](../../../apps/server/src/app/admin/studio/output.ts)。[专项测试](../../../apps/server/tests/studio.test.mjs)检查参数重放、种子和画幅 |
| [src/app/admin/catalog.tsx](../../../apps/server/src/app/admin/catalog.tsx) | 壁纸管理的看图、网格、列表、组合筛选及翻页。概览复用网格。看图模式按当前规格展示静态预览和配色，同页缩略图用作品 ID 关联选择。打开大图才加载分发成品或播放视频 |
| [src/app/admin/api-docs/](../../../apps/server/src/app/admin/api-docs/page.tsx) | 后台设置页提供接口说明和请求示例。[契约路由](../../../apps/server/src/app/openapi.yaml/route.ts)构建时从共享 OpenAPI 生成静态 `/openapi.yaml`，Workers 构建由[静态资源脚本](../../../apps/server/scripts/cloudflare-assets.mjs)将契约复制进 ASSETS，运行时不读仓库 |
| [src/app/admin/editor.tsx](../../../apps/server/src/app/admin/editor.tsx) | 作品与分组表单、预览、保存顺序。[media.ts](../../../apps/server/src/app/admin/media.ts) 只在浏览器处理文件 |
| [批量上传](../../../apps/server/src/app/admin/batch-upload.tsx) 与 [批量管理](../../../apps/server/src/app/admin/batch-manage.tsx) | 前者管理当前会话的文件队列、逐项重试和进度，后者基于当前分页快照发送增量操作。[batch.css](../../../apps/server/src/app/admin/batch.css) 管理两种弹窗和窄屏布局 |
| [src/app/admin/database/](../../../apps/server/src/app/admin/database/page.tsx) | 独立的只读表浏览页，与图库共用[登录表单](../../../apps/server/src/app/admin/login.tsx)和会话。经[数据库路由](../../../apps/server/src/app/admin/api/database/route.ts)调用[表查询](../../../apps/server/src/lib/table-browser.ts)，不依赖分发域名或存储桶 |
| [src/app/admin/api/](../../../apps/server/src/app/admin/api/) | 除只读数据库路由外，`session`、`upload`、`library` 分别调用 [session.ts](../../../apps/server/src/lib/session.ts)、[upload.ts](../../../apps/server/src/lib/upload.ts)、[admin.ts](../../../apps/server/src/lib/admin.ts) |
| [src/app/api/v1/agent/](../../../apps/server/src/app/api/v1/agent/) | [独立令牌和授权](../../../apps/server/src/lib/agent.ts)，不修改管理员会话。读操作跳过签名，管理命令复用 [admin.ts](../../../apps/server/src/lib/admin.ts)，文件写入由 [store-upload.ts](../../../apps/server/src/lib/store-upload.ts) 和网页共用 |
| [tools/admin](../../../tools/admin/) | `index.mjs` 解析参数并顺序执行，`client.mjs` 隔离环境和凭据，`commands.mjs` 管理资料与分组，`upload.mjs` 调用本机 FFmpeg 生成临时规格。仅 CLI 引用服务端的校验结构，Workers 不导入本地工具。见[命令与测试](../../API接口/Agent后台管理.md) |
| [src/app/api/v1/](../../../apps/server/src/app/api/v1/) | 公开列表、详情、健康检查、可信工具发布和开发期模拟桶读取。[http.ts](../../../apps/server/src/lib/http.ts) 统一响应、分发域名和 CLI 鉴权 |
| [src/lib/discovery.ts](../../../apps/server/src/lib/discovery.ts) | 分类、专题、专题分页和首页聚合。复用公开作品投影与分发地址校验 |
| [src/lib/manifest.ts](../../../apps/server/src/lib/manifest.ts) 与 [catalog.ts](../../../apps/server/src/lib/catalog.ts) | 前者定义作品清单、分发规格和对象键，后者负责发布事务、公开查询、分页和 URL 生成 |
| [src/lib/database.ts](../../../apps/server/src/lib/database.ts) 与 [r2.ts](../../../apps/server/src/lib/r2.ts) | `CatalogStore` 提供查询、批量事务和对象元数据读取。网页写桶由[上传路由](../../../apps/server/src/app/admin/api/upload/route.ts)选择绑定或 S3 客户端 |
| [db/](../../../apps/server/db/README.md) | 0001 建立图库与公开视图，0002 增加单管理员会话，0003 分别为 [D1](../../../apps/server/db/migrations/0003_numeric_ids.sql) 和 [PostgreSQL](../../../apps/server/db/postgres/0003_numeric_ids.sql) 引入自增主键，双方共用 [0004](../../../apps/server/db/migrations/0004_image_sources.sql) 记录母版和待清理文件。构建和启动都不自动迁移 |
| [tests/catalog.test.mjs](../../../apps/server/tests/catalog.test.mjs) | Node 测试使用内存 SQLite 和模拟对象元数据，覆盖登录、文件校验、关联、可见性、分页与事务回滚 |

## 运行环境

[数据库入口](../../../apps/server/src/lib/database.ts)按 `DATABASE_URL` 选择驱动。业务查询使用绑定参数，PostgreSQL 适配层转换占位符。数据库只登记作品、文件元数据及对象键，文件字节进入 R2。由 `R2_BUCKET` 选择线上单桶布局，未配置时保留原双桶布局，切换模式不会搬迁已有对象。

| 环境 | 数据库与存储 | 配置入口 |
| --- | --- | --- |
| 本地 Next.js 开发 | 未设置 `DATABASE_URL` 时使用 Wrangler 模拟 D1 和双桶。SQLite 与本地文件固定保存在服务目录的 `.wrangler/state/v3/`，迁移、服务与 CLI 共用[本地状态](../../../apps/server/db/README.md) | [next.config.ts](../../../apps/server/next.config.ts) · [配置样例](../../../apps/server/.env.example) |
| Cloudflare Workers | OpenNext 构建，生产使用 `DB`、`MEDIA` 原生绑定，aws4fetch 仅为成品签名，勿设置 `DATABASE_URL`。全局 `cf` 管理平台资源，不参与应用构建 | [OpenNext](../../../apps/server/open-next.config.ts) · [Wrangler](../../../apps/server/wrangler.jsonc) · [操作指南](../../../deploy/cloudflare/操作指南.md) |
| Node standalone / Docker | 设置 `DATABASE_URL` 连接 PostgreSQL，使用 postgres 驱动和 aws4fetch 签名访问 R2。本机启动脚本与 Docker 构建分别补齐静态资源 | [启动脚本](../../../apps/server/scripts/start.mjs) · [Dockerfile](../../../apps/server/Dockerfile) · [Compose](../../../deploy/docker/compose.yaml) · [1Panel](../../../deploy/1panel/README.md) |

## 命令行发布

[发布工具](../../../tools/publish/index.mjs)和服务端共用[清单约束](../../../apps/server/src/lib/manifest.ts)。[共享图片模块](../../../packages/media-processing/image.mjs)服务于网页 Canvas 与[离线 FFmpeg](../../../tools/image/README.md)。新静态母版按版本写入受限目录。发布事务保存当前母版键与完整摘要，旧作品保留原有地址。分发规格为实际宽高时使用 16 位摘要前缀，核验仍使用完整 SHA-256。

管理后台替换时校验作品编号、更新时间和设备范围，数据库批次在冲突时回滚。下架和删除分开处理。删除及替换将撤下的分发文件登记到 `retired_assets`，由[本地离线命令](../../../tools/publish/cleanup.mjs)核对引用后清理。历史母版不进入清理队列，已上传但登记失败的对象需另行核查。

[发布接口](../../../apps/server/src/app/api/v1/admin/wallpapers/route.ts)先鉴权，再核对两类对象的大小、类型和上传时记录的摘要。[数据库适配层](../../../apps/server/src/lib/database.ts)通过 D1 批处理或 PostgreSQL 事务写入完整清单。失败时数据库回滚，已经上传的对象仍在桶里，可供重试复用。

工具通过 `PUBLISH_TOKEN` 调用 `POST /api/v1/admin/wallpapers`。同一 slug 会替换全部设备的资源登记，保留作品编号、创建时间和首次发布时间。同一设备、用途、规格沿用原有资源编号，删除清单未保留的规格。调整清单或 R2 客户端路径时同步核对仓库根目录的 `tools/publish/index.mjs`，该工具直接导入服务端的 `manifest.ts` 和 `r2.ts`。

## 创作工坊

管理员访问 `/admin/studio` 时服务端通过请求头验证会话，未登录只返回登录界面。`?style=silk` 可直接打开丝绸光影，省略或无法识别风格时使用柔光磨砂玻璃。[编辑与选片](../../../apps/server/src/app/admin/studio/studio.tsx)共用当前序号、参数和勾选。[引擎入口](../../../apps/server/src/app/admin/studio/engine.ts)按种子和目标尺寸重绘候选、预览和成品，切换预设时撤销待绘制的旧图。

[配方](../../../apps/server/src/app/admin/studio/model.ts)保存类型、种子、画幅、色板和两项调节值。玻璃的 `frost` 对象包含构图、光源方向和水平位置，丝绸的 `silk` 对象包含构图、光源方向和绸面旋转角度。仅这两种材质支持版本 2，按六种构图轮换并启用新光照。版本 1 使用原来的三种构图与照明，点击构图或重置时升级。构图键顺序参与种子映射，修改时应保持旧版顺序。导入会校验版本和字段，参数只保存在浏览器和导出的 JSON 中。

[精选](../../../apps/server/src/app/admin/studio/curation.ts)仅采样玻璃、丝绸已绘制的底片。每批按原序号收集 96 × 64 明度图，按亮度分布和相邻三点的明暗变化排除极端曝光与密集纹理。同一构图内用明度相关性和平均绝对差去重，按对比度和细节密度排序，每组取前三分之一并向上取整。切换视图复用结果，修改参数或数量后重新采样。筛选只影响可见序号，保留已勾选项，导出和入库始终按原候选索引取图。

默认的[柔光磨砂玻璃](../../../apps/server/src/app/admin/studio/frost.ts)在首次绘制时创建一个离屏 WebGL 2 上下文，预览、选片和导出复用同一程序。[GLSL 着色器](../../../apps/server/src/app/admin/studio/frost-shader.ts)按曲面距离和法线近似三层玻璃的边缘折射、散射与投影。单个全屏三角形即可完成每块的像素计算，无需场景库。按全图坐标绘制至多 1024 × 1024 的瓦片，立即复制到目标 Canvas 2D。每行瓦片之间让出线程，检查取消状态并重新绑定本图参数。

[丝绸光影](../../../apps/server/src/app/admin/studio/silk.ts)在浏览器首次绘制该风格或其缩略图时动态加载 [Three.js r180](../../../apps/server/package.json)。平面网格随种子弯曲、收束、起伏，用深度缓冲处理前后遮挡。[着色器](../../../apps/server/src/app/admin/studio/silk-shader.ts)根据法线、丝束方向和邻近褶峰的遮光程度计算丝光。长边不超过 432 像素的缩略图用 48 × 120 格，其余用 128 × 320 格。各图共享渲染器，正交相机按整图坐标分块取景，每块至多 1024 × 1024 像素。每行检查取消状态并恢复视口，完成或中止时释放本张网格和材质。

两种材质均要求 WebGL 2，浏览器不支持时仍可选七种 Canvas 2D 风格。分块仅限制离屏缓冲大小，完整目标画布及编码仍受设备内存限制。参数、三维几何和取消检查见 [studio.test.mjs](../../../apps/server/tests/studio.test.mjs)。

[流光曲面](../../../apps/server/src/app/admin/studio/glass.ts)按像素位置计算曲面轮廓、两侧反光和边缘亮线，用固定抖动缓解色带。按行分块使用整图坐标，每块绘制前检查取消信号。预览绘制完成后一次性更新显示，避免在调节参数时显示半幅图片。其余六种风格继续使用路径和渐变绘制。

下载只生成临时文件。批量入库时读取分组，串行编码勾选项，每张编码结束后释放高清画布。停止或生成失败时不打开队列。成功后交给原有 `BatchUpload` 查重、设置资料和保存。工坊仅覆盖本次表单的默认设备与来源，不写管理员偏好。后续请求按原流程逐次校验会话。详见[操作说明](../../产品设计/管理后台/README.md#创作工坊)。

## 访客网站

路由组 `(web)` 不进入 URL。网站、管理后台和服务共享构建，默认使用本站数据源。首页、列表、分类、专题和作品详情按请求渲染。本站模式直接复用图库查询，外部模式由服务端请求配置的公开接口。首屏与页面元数据在单次请求中复用查询，展示详情排除临时成品链接。搜索和翻页在浏览器调用公开列表，不带管理 Cookie。切换条件时取消旧请求，预览加载失败时回退到缩略图。

[Stage](../../../apps/server/src/app/%28web%29/stage.tsx) 在详情页将公开预览图或视频封面交给设备组件。首屏可直接渲染笔记本，浏览器接管后检查图片加载状态。各屏幕使用同一地址居中裁切，动画期间按面板分区显示，结束时移除分片。设备选择仅保留在当前作品组件内。纯净预览隐藏设备并保留选项，翻到其他作品时重置。设备切换不请求成品，也不切换图库的 `target`。

独立页面使用 Next.js Link，网格关闭批量预取。返回列表时从共享布局恢复最近一次打开作品前的列表和滚动位置。旧片段地址在浏览器转换为稳定路径。无效、下架、隐藏和空分类或专题返回 404。公开页生成规范链接和分享元数据，[网站地图](../../../apps/server/src/app/sitemap.ts)按桌面游标遍历公开目录和作品，[抓取规则](../../../apps/server/src/app/robots.ts)排除管理页、接口和本机收藏。

[source.ts](../../../apps/server/src/app/%28web%29/source.ts) 规范化 `NEXT_PUBLIC_WEB_CATALOG_URL`。留空时直接调用本站公开接口，外部模式下浏览器经[只读转发路由](../../../apps/server/src/app/%28web%29/web-api/%5B...path%5D/route.ts)查询指定站点。目标由构建配置决定，限定桌面首页、分类、专题、作品列表、详情和附件地址，不转发凭据，不跟随重定向，不代理图片。远端失败不自动切换数据源。验证见[专项测试](../../../apps/server/tests/web-catalog.test.mjs)。

分享只写入作品 slug。收藏使用 `localStorage` 的 `yunyu.web.favorites.v1` 保存展示摘要，外部图库追加规范化来源作为后缀，打开时重新查详情。点击下载调用[附件接口](../../../apps/server/src/app/api/v1/wallpapers/%5Bid%5D/download/route.ts)，`browserDownload` 通过公开视图重新匹配 slug、设备和成品摘要，不接收对象键或自定义文件名。单桶签名包含附件文件名，本机模拟桶使用同源下载。失败时允许重新选择或重试。网页只取链接，文件传输与保存交给浏览器。

[客户端下载页](../../../apps/server/src/app/%28web%29/download/page.tsx)在构建时导入 [Mac 更新清单](../../../version/version.json) 的 `latest`，展示版本、DMG 链接和十进制 MB 大小。Worker 与 Docker 使用同一份清单，[镜像构建上下文](../../../.dockerignore)只放行这个版本文件。发布顺序见 [macOS 更新来源](../../../deploy/macos/README.md#更新来源)。

## 单管理员后台

数据库页面只读当前 SQLite / D1 库或 PostgreSQL 当前模式的实体表。每次查询先验证会话，再按数据库目录匹配表名，排除 SQLite 和 Cloudflare 内部表。只从元数据构造并转义标识符，分页参数绑定，按主键顺序读取。部分凭据列（包括 `admin_access.session_hash`）在 SQL 查询时替换为「已隐藏」。新建包含敏感字段的表时应同步检查 [projection](../../../apps/server/src/lib/table-browser.ts) 的脱敏范围。

看图模式在图片加载完成时用 48 × 32 的 Canvas 采样，按亮度从预览中选取最多六个颜色。切换成品重新采样，跨域限制导致像素不可读时回退到入库主色。配色只在浏览器使用，不写回数据库。视图偏好沿用本机 `yunyu.view`，未设置时使用 `studio`，保留已有 `grid` 和 `list`。

1. `/admin` 使用独立的 `ADMIN_PASSWORD` 登录。页面请求走 `/admin/api/*`，写操作检查来源和自定义请求头，客户端不接触发布令牌或存储密钥。
2. 选图或视频时在本机预处理。单件视频由[短片编码器](../../../apps/server/src/app/admin/video-preview.ts)通过 Mediabunny 和 WebCodecs 截取开头最多六秒，静音转成 H.264 MP4。重新探测视频轨和时长，以 `video_preview/p720` 随封面登记。编码失败、执行超时或超过 2 MiB 时仍可用封面和原片上传。点击保存后，编辑器逐个调用 `PUT /admin/api/upload`。服务端校验大小与摘要，按规格生成对象键。单桶上传跳过与母版重复的成品，发布时按摘要、类型和字节数复用原件。
3. 文件齐备后，编辑器调用 `POST /admin/api/library`。新建时复用发布核验，草稿与已发布作品都写入文件登记。修改资料及上下架不重新上传。旧桌面视频缺少预览片时，网页编辑器复用同一编码器并只上传短片。`addVideoPreview` 核对原片摘要、短片规格和存储对象后，在同一事务中更新版本并插入新资源。已登记的规格、发布状态和分组保持不变。列表通过 `GET /admin/api/library` 刷新。
4. 列表查询在计数和分页前用同一个 `EXISTS` 匹配成品类型及设备，返回作品的全部规格供编辑。快捷上下架提交 `changeStatus`，服务端在一条更新语句里校验当前状态和发布所需的分类可见性，仅更新状态与时间，保留首次发布时间和作品关联。

批量静态图上传在浏览器中串行计算 SHA-256 和缩略图，只保留文件引用和小图。按 80 个一组使用 `checkImages` 查询母版索引。提交前重新查重，逐张复用单件的规格编码、条件上传和 `create` 登记。重试沿用原 slug，登记响应丢失时可通过摘要和 slug 识别已有作品。停止按钮让在途作品先完成，关闭页面不提供跨会话续传。未登记的桶对象不会自动删除。

静态图追加设备版本由看图模式或编辑器打开，也可用 [CLI](../../API接口/Agent后台管理.md#为已有作品添加设备版本) 的 `wallpaper add-target`。两端只上传新设备的图，分别通过网页会话与 Agent 权限检查，向管理接口提交 `addTarget`。[清单校验](../../../apps/server/src/lib/manifest.ts)限制同一设备的静态规格，[图库服务](../../../apps/server/src/lib/catalog.ts)只核验新增对象。用数字编号、slug 和更新时间校验当前作品，在事务中再次检查版本与设备空缺，只推进更新时间、插入新资源并排除已引用的清理项。主表的原件、主色、首次发布时间及分组不变。原图按摘要存放，单桶使用新设备原件作为该端原尺寸成品，双桶分发等比例 JPEG。无需数据库迁移。

批量管理对每件作品提交一次 `organize` 或携带版本的 `changeStatus`。按 slug、数字编号和更新时间限制写入，分类和增量关联在同一作品的事务中提交。追加关联保留现有专题顺序。具体参数见[管理接口](../../API接口/README.md)。不新增服务端表或迁移。

[浏览器处理](../../../apps/server/src/app/admin/media.ts)使用 Canvas 缩放、采样主色，选择视频时才加载 Mediabunny 估算前 150 个视频包的平均帧率并读取编码和时长。封面使用浏览器解码的视频帧。网页处理不依赖服务端原生编解码器。

[会话](../../../apps/server/src/lib/session.ts)使用独立随机 Cookie，数据库仅保存带密钥的摘要。登录替换旧会话，退出立即撤销。每次上传按单个文件缓冲、核验 SHA-256 并条件写入，逐个上传控制峰值。命令行和网页共用对象键规则与发布核验。[管理逻辑](../../../apps/server/src/lib/admin.ts)新建作品时一并提交分组关联。编辑只改资料、状态与关联表，保留原文件和首次发布时间。公开资源下架后的直链处理见下文。

## 查询与下载

作品、资源、分类、标签和专题在库内用自增整数关联。发布和编辑在同一写入批次中按 slug 查找数字外键。公开接口的 `id`、详情地址和分页游标仍使用作品 slug，列表默认按发布时间和 slug 倒序，也可同时反转这两个字段并使用对应的升序游标。后台额外返回 `db_id`，供展示和精确查找。

[图库查询](../../../apps/server/src/lib/catalog.ts)使用 `catalog_entries` 视图。一件作品出现在指定设备列表中，需要分类可见、作品已发布，并且同一设备拥有缩略图和至少一份正式成品。跨设备的文件不能拼成一条有效记录。

[首页和专题](../../../apps/server/src/lib/discovery.ts)复用上述视图。目录查询先按设备过滤，用窗口函数一次计算各组可用作品数量和首张封面。专题成员按关联排序值升序、发布时间和 slug 倒序翻页。首页并行查询精选专题成员、最新作品、分类和专题，返回限量摘要，不读取 R2 文件。精选取自唯一 slug 为 `featured` 的可见专题，未配置时返回空数组。已有表结构即可支持。

作品搜索对标题、slug、分类名和标签名做参数绑定的字面包含匹配。标签使用 `EXISTS` 避免多标签重复行。当前采用 SQL 子串查询，尚未做大图库性能验证。

线上 `MEDIA_BASE_URL` 只分发 `thumbnails/` 和 `previews/`，两者从上传起可公开读取。下载规格保存在 `downloads/`，原件保存在 `originals/`。原尺寸登记与母版共用对象键，超过 4K 的源图保留原尺寸档。撤下登记不删除原件。

公开详情验证作品和设备，管理列表验证登录后，由 `assetUrl` 为 image 和 video 返回 600 秒的 R2 S3 GET 链接。Worker 不转发文件，缺少签名配置时请求失败。下架后公开接口不再签发，已经签发的地址仍可用至到期。仅开发模式提供本地模拟桶直链。

[接口契约](../../../packages/api-contracts/openapi.yaml) · [部署配置](../../../deploy/README.md) · [验证与限制](../../知识库/服务端/2026-12-28_图库发布与R2分发.md)
