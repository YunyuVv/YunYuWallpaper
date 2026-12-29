# 壁纸发布工具

在仓库根目录使用 Node.js 24 和 ffprobe。把[示例](example.json)复制到选定成品所在的目录，按实际文件修改清单。文件路径相对于清单，静态壁纸可用[图片工具](../image/README.md)直接生成清单和多档 JPEG。只处理清单里明确列出的文件。

```sh
node tools/publish/index.mjs /绝对路径/清单.json
node tools/publish/index.mjs /绝对路径/清单.json --local
```

- 默认只检查并输出元数据。检测文件类型、像素尺寸、视频时长、编码、帧率、文件大小和 SHA-256。可选主色格式为 `#RRGGBB`。
- `--local` 使用[后端本地环境](../../apps/server/README.md)的 Wrangler 模拟桶和同一个 `PUBLISH_TOKEN`。默认服务为 `http://127.0.0.1:16666`，可通过 `PUBLISH_SERVER` 调整本地端口。模拟器每次将单个文件读入内存，建议用短视频测试。
- `--remote` 会真实上传并发布。单独配置 HTTPS 的 `PUBLISH_SERVER`、发布令牌及[环境样例](../../apps/server/.env.example)里的 R2 账户和独立写入凭据。线上单桶设置 `R2_BUCKET`，双桶模式配置两个桶名。不要将单桶变量带入本地模拟环境。工具直接从文件向 R2 单次 PUT，暂未实现分片续传。不要将写入密钥交给客户端或放入清单。
- 单桶与双桶均限制 `original` 访问。新静态图片按 `originals/<slug>/<摘要前16位>.<扩展名>` 存放，旧母版与视频沿用旧键。相同静态作品更换母版请走网页替换操作。公开版本按内容摘要命名，上传完成后服务端核对R2 对象元数据，单桶中相同的原件和成品只上传一次。相同内容重试可复用已上传的文件。
- **相同 slug 的清单会整体替换该作品的资源登记。** 再次发布需保留所有希望继续展示的终端与规格。作品编号与首次发布时间保留，同一设备、用途、规格的资源沿用原编号，已有分类不会被自动改名或重新显示。失败后数据库保持原状，已上传对象不会自动删除。公开预览在上传后就可能经直链访问。单桶的成品下载链接在签发 600 秒后过期。
- `target` 支持 `desktop`、`phone`、`tablet`。每端需要一张 `thumbnail` 和至少一份 `image` 或 `video`。视频可加 `video_preview`、`video_cover`，静态详情可加 `preview`。同一端同一用途通过 `variant` 区分尺寸或编码。slug 和 variant 仅用小写英文字母、数字及分隔用的短横线。

视频成品可在示例的 assets 中增加以下条目。

```json
{ "target": "desktop", "role": "video", "variant": "1080p", "path": "desktop.mp4" }
```

## 本地旧文件清理

作品替换、重新发布或删除后，已撤下的静态分发对象进入 `retired_assets`。先从仓库根目录预览。确认目标状态目录后，暂停写入并备份整个 `apps/server/.wrangler/state`，再显式执行清理。

```sh
node tools/publish/cleanup.mjs --local
node tools/publish/cleanup.mjs --local --apply
```

[清理命令](cleanup.mjs)只访问 Wrangler 本机模拟绑定，支持与开发服务相同的 `WALLPAPER_LOCAL_STATE`。每批最多 100 项，逐项核对版本和数据库引用，成功删除公开对象后才移除登记。失败可重试。重新发布已引用的键会退出清理列表。清理时保持停止写入，数据库与对象存储没有跨系统事务。该命令不清理私有母版、未成功登记的上传或远程桶。
