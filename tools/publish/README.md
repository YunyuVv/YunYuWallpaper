# 壁纸发布工具

在仓库根目录使用 Node.js 24 和 ffprobe。把[示例](example.json)复制到选定成品所在的目录，按实际文件修改清单。文件路径相对于清单，缩略图、预览图和正式壁纸需提前准备好。只处理清单里明确列出的文件。

```sh
node tools/publish/index.mjs /绝对路径/清单.json
node tools/publish/index.mjs /绝对路径/清单.json --local
```

- 默认只检查并输出元数据。检测文件类型、像素尺寸、视频时长、编码、帧率、文件大小和 SHA-256。可选主色格式为 `#RRGGBB`。
- `--local` 使用[后端本地环境](../../apps/server/README.md)的 Wrangler 模拟桶和同一个 `PUBLISH_TOKEN`。默认服务为 `http://127.0.0.1:3000`，可通过 `PUBLISH_SERVER` 调整本地端口。模拟器每次将单个文件读入内存，建议用短视频测试。
- `--remote` 会真实上传并发布。单独配置 HTTPS 的 `PUBLISH_SERVER`、发布令牌及[环境样例](../../apps/server/.env.example)里的 R2 账户、两个桶及写入凭据。工具直接从文件向 R2 单次 PUT，暂未实现分片续传。不要将写入密钥交给客户端或放入清单。
- `original` 对应私有桶的 `originals/<slug>`。已有母版摘要不同时停止，不允许覆盖。公开版本按内容摘要命名，上传完成后服务端核对两类桶内的对象元数据。相同内容重试可复用已上传的文件。
- **相同 slug 的清单会整体替换该作品的资源登记。** 再次发布需保留所有希望继续展示的终端与规格。作品首次发布时间保留，已有分类不会被自动改名或重新显示。失败后数据库保持原状，已上传对象不会自动删除。公开桶中的文件在上传后就可能经直链访问，撤下或替换登记不撤销旧直链。
- `target` 支持 `desktop`、`phone`、`tablet`。每端需要一张 `thumbnail` 和至少一份 `image` 或 `video`。视频可加 `video_preview`、`video_cover`，静态详情可加 `preview`。同一端同一用途通过 `variant` 区分尺寸或编码。slug 和 variant 仅用小写英文字母、数字及分隔用的短横线。

视频成品可在示例的 assets 中增加以下条目。

```json
{ "target": "desktop", "role": "video", "variant": "1080p", "path": "desktop.mp4" }
```
