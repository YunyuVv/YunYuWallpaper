import styles from "./page.module.css";

export const metadata = { title: "图库 API · 云屿壁纸" };

/** 文档按调用方分组，只给无副作用的公开查询提供直接访问入口。 */
const endpoints = [
  ["GET", "/api/v1/health", "检查服务进程，不检查数据库或存储。", "/api/v1/health"],
  ["GET", "/api/v1/config", "按 platform 获取公开生效配置。必填 web、macos、windows、ios 或 android 之一。", "/api/v1/config?platform=macos"],
  ["GET", "/api/v1/support", "兼容旧版，获取网站与 macOS 的在线客服开关。", "/api/v1/support"],
  ["GET", "/api/v1/home", "按 target 获取首页精选、最新上架、分类及专题。", "/api/v1/home?target=desktop"],
  ["GET", "/api/v1/categories", "按 target 分页查看有可下载壁纸的分类、封面及作品数。", "/api/v1/categories?target=desktop"],
  ["GET", "/api/v1/collections", "按 target 分页查看可见专题、封面及作品数。", "/api/v1/collections?target=desktop"],
  ["GET", "/api/v1/collections/{id}", "传专题 slug 和 target 查看作品。专题隐藏或没有适用作品时返回 404。"],
  ["GET", "/api/v1/wallpapers", "必传 target，可选 category、q（标题、标识、分类或标签）、sort（latest 或 oldest）、limit（1–50）和 cursor。", "/api/v1/wallpapers?target=desktop&limit=10"],
  ["GET", "/api/v1/wallpapers/{id}", "使用列表中的 id（作品 slug）和相同的 target，返回作品资料和 assets。未发布或设备不匹配时返回 404。"],
  ["GET", "/api/v1/wallpapers/{id}/download", "网页保存文件时传 target 和成品的 sha256，返回 url 和 filename。单桶附件地址有效期 10 分钟。"],
  ["GET", "/api/v1/agent/library", "独立 Agent 令牌。查询作品、分组、统计和权限，支持 id 精确查找，不返回下载地址。"],
  ["POST", "/api/v1/agent/library", "按令牌权限查重、整理、编辑、追加设备版本或上下架。已上架作品追加版本还需 wallpaper:publish。修改作品必须提交当前版本。"],
  ["PUT", "/api/v1/agent/upload", "需要 wallpaper:write。文件及元数据格式与网页上传一致，每份最多 32 MiB。"],
  ["POST", "/api/v1/admin/wallpapers", "发布工具专用。使用 Bearer 发布令牌，提交已上传的完整作品清单。同一 slug 会替换全部设备的资源登记。"],
] as const;

const management = [
  ["GET", "/admin/api/config", "读取已注册配置的默认值、平台覆盖、表单定义和版本。"],
  ["POST", "/admin/api/config", "提交 config_key、version、default_value 和 platform_values。版本冲突返回 409，重新读取后再编辑。"],
  ["POST", "/admin/api/support", "更新一个平台的客服开关。platform 为 web 或 macos，enabled 为布尔值。返回保存后的双端状态。"],
  ["POST", "/admin/api/session", "提交 JSON 字段 password，成功后保存会话 Cookie。新登录会替换旧会话。"],
  ["GET", "/admin/api/database", "只读查看当前数据库的表与记录。table 默认为 wallpapers，page 从 1 开始，size 可选 20、50、100。返回表名列表、列名、当页记录和总数，凭据字段已隐藏。"],
  ["GET", "/admin/api/library", "按 q、category、status、type（image 或 video）、target 组合筛选。q 搜标题，q=%231 精确查找编号 #1。作品和分组的 db_id 为数字编号，id 为 slug。类型和设备须匹配同一成品。page 从 1 开始，每页 24 件，按 updated_at_ms 倒序。"],
  ["PUT", "/admin/api/upload", "每次传一份二进制文件，最多 32 MiB。Content-Type 与 meta.mime_type 一致，X-Yunyu-File 请求头为 { id, meta } 的 JSON 字符串。"],
  ["POST", "/admin/api/library", "action 支持 create、edit、addTarget、replace、delete、checkImages、organize、changeStatus、saveGroup 和 removeGroup。addTarget 传 id、db_id、updated_at_ms、target、original 和 assets，只添加缺少的设备，保留已有规格和状态。replace 沿用 create 清单，delete 传作品 id，两者均需 db_id、updated_at_ms。edit 须传完整标签和专题 ID 数组。单独上下架用 changeStatus，另传 id 和 status（published 或 archived），批量操作另传 version 对象，包含 db_id 和 updated_at_ms。checkImages 传 hashes 数组（1–80 个 SHA-256）。organize 逐件传 id、db_id、updated_at_ms、tags、collections 及可选 category，保留原有关联。"],
  ["DELETE", "/admin/api/session", "注销当前会话并清除 Cookie。"],
] as const;

// 示例值仅演示结构。实际 SHA-256 与字节数来自上传前计算的文件信息。
const sample = {
  slug: "summer-breeze", title: "风吹过夏天", source_type: "ai",
  category: { slug: "anime", name: "二次元" },
  original: { mime_type: "image/png", size_bytes: 9726887, sha256: "a".repeat(64) },
  assets: [
    { target: "desktop", role: "thumbnail", variant: "640x360", width: 640, height: 360,
      mime_type: "image/jpeg", size_bytes: 45702, sha256: "b".repeat(64) },
    { target: "desktop", role: "image", variant: "3840x2160", width: 3840, height: 2160,
      mime_type: "image/jpeg", size_bytes: 2189270, sha256: "c".repeat(64) },
  ],
};

/** 请求路径、方法和使用条件保持在同一区域，便于窄屏阅读。 */
function Routes({ entries }: { entries: readonly (readonly [string, string, string, string?])[] }) {
  return <div className={styles.routes}>{entries.map(([method, path, note, example]) =>
    <article key={method + path}>
      <strong>{method}</strong><code>{path}</code>
      {example && <a href={example} target="_blank" rel="noopener">查看响应 ↗</a>}
      <p>{note}</p>
    </article>
  )}</div>;
}

/** 静态接口说明只提供公开查询和脱敏示例，不发起写请求或读取会话。 */
export default function ApiDocs() {
  return <main className={styles.docs}>
    <nav><a href="/admin">← 云屿壁纸</a><a href="/openapi.yaml" download="yunyu-openapi.yaml">下载 OpenAPI 3.1 ↓</a></nav>
    <h1>图库 API</h1>
    <p>客户端只需访问公开的 GET 接口。设备参数 target 支持 desktop、phone、tablet。</p>
    <h2>客户端与发布工具</h2>
    <Routes entries={endpoints} />
    <h2>浏览与下载</h2>
    <pre>{`GET /api/v1/wallpapers?target=desktop&q=风&sort=latest&limit=10
GET /api/v1/wallpapers/{id}?target=desktop`}</pre>
    <p>使用 thumbnail_url 展示列表。翻页时保持设备、筛选与排序不变，把 next_cursor 传给 cursor，直到返回 null。详情中选择 role 为 image 或 video 的资源下载，核对 size_bytes 和 sha256。单桶模式下下载链接 10 分钟有效，过期后重新获取详情。preview 和 video_cover 仅用于预览。</p>
    <h2>网页管理</h2>
    <p>管理接口使用同源 Cookie，与 CLI 发布令牌独立。写请求需匹配 Origin 与 Host，并设置 X-Yunyu-Admin: 1。除二进制上传外，请求体使用 JSON。</p>
    <Routes entries={management} />
    <h2>添加壁纸</h2>
    <ol>
      <li>登录，获取已有分类。需要新建时向管理列表提交下方分类示例。</li>
      <li>为作品选择唯一的小写 slug。依次上传母版、缩略图及正式成品。单桶模式下与母版相同的成品只需登记。请求头中的 id 与 slug 一致。母版 meta 使用 OpenAPI 的 File 字段，分发版使用 Asset 字段并补充 target。每个设备需一张 thumbnail 和至少一份 image 或 video。</li>
      <li>创建示例中的摘要为占位值，请替换为本次上传的实际清单。分类须已存在，状态可选 draft 或 published。草稿和下架不撤销已上传的公开文件直链。</li>
    </ol>
    <pre>{`POST /admin/api/library
{"action":"saveGroup","kind":"categories","id":"anime","name":"二次元","visible":true,"order":0}

PUT /admin/api/upload
Content-Type: image/png
X-Yunyu-File: ${JSON.stringify({ id: sample.slug, meta: sample.original })}

POST /admin/api/library
${JSON.stringify({ action: "create", item: sample, status: "published", tags: [], collections: [] }, null, 2)}`}</pre>
    <h2>常见响应</h2>
    <p>400 参数或文件校验失败 · 401 未登录或授权失败 · 403 来源不符 · 404 作品不可用 · 409 内容冲突 · 413 文件过大 · 429 登录限速 · 503 配置缺失或服务不可用。</p>
  </main>;
}
