# 图库 API

[OpenAPI 契约](../../packages/api-contracts/openapi.yaml)定义各端共享的字段、参数和错误响应。[Next.js 路由](../../apps/server/src/app/api/v1/)负责处理请求。新增或修改接口时同步更新契约与脱敏示例。

| 方法和路径 | 用途 | 调用条件 |
| --- | --- | --- |
| `GET /api/v1/health` | 服务进程存活检查 | 不检查数据库或 R2 连通性 |
| `GET /api/v1/wallpapers` | 分页查询可用作品 | 必传 `target`，可选 `category`、`limit`、`cursor` |
| `GET /api/v1/wallpapers/{id}` | 返回当前设备的公开资源和摘要 | 传列表返回的 `id` 与相同的 `target` |
| `POST /api/v1/admin/wallpapers` | 核验已上传的对象并发布完整清单 | 可信发布端使用 Bearer 令牌，客户端不持有该令牌 |

设备参数可取 `desktop`、`phone` 或 `tablet`。列表默认每页 20 条，最多 50 条。将 `next_cursor` 作为下一页的 `cursor`，保持设备和分类不变，直到返回 `null`。

## 从列表到下载

按[本地运行说明](../../apps/server/README.md)启动服务并初始化图库。下例假定已发布示例作品 `green-hills`，新空库的列表为 `items: []`，查询不存在或对当前设备不可见的作品会返回 404。

```sh
curl -fsS 'http://localhost:3000/api/v1/wallpapers?target=desktop&limit=10'
curl -fsS 'http://localhost:3000/api/v1/wallpapers/green-hills?target=desktop'
```

用 `thumbnail_url` 展示列表，再从详情的 `assets` 中选择 `image` 或 `video`，按 `url` 下载并用 `sha256` 核对内容。封面和预览只用于展示。发布与替换规则见[发布工具](../../tools/publish/README.md)。
