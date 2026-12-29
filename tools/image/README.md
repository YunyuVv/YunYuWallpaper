# 静态图片处理

从仓库根目录使用 Node.js 24、FFmpeg 和 ffprobe。输入一张原图和一个尚不存在的输出目录。命令仅生成文件及清单，保留原图。示例中的 `壁纸素材/` 不随仓库分发，请替换为本地原图路径。

```sh
node tools/image/index.mjs \
  '壁纸素材/绿色自然/风过青丘/成品/风过青丘-3840x2160.png' \
  ./green-hills-export green-hills 风过青丘 nature 绿色自然 ai desktop
node tools/publish/index.mjs ./green-hills-export/manifest.json
```

参数依次为原图、输出目录、作品 slug、标题、分类 slug、分类名、来源和设备。作品 slug 填 `-` 会生成 20 位标识。来源默认 `ai`，设备默认 `desktop`。支持本机 FFmpeg 可解码的 PNG、JPEG、WebP、AVIF 和 HEIC 静态图。

[共享规则](../../packages/media-processing/image.mjs)按长边生成 640 缩略图、1600 预览图和 1920、2560、3840 三档 JPEG 成品。保持比例，透明处铺白，达到原始尺寸即停止增加成品档位。用缩略图采样主色，用实际文件计算字节数和完整 SHA-256。校验结果输出到终端。清单通过相对路径引用原图，移动目录时需检查该路径。

为线上单桶准备清单时，生成和远程发布都需设置相同的 `R2_BUCKET`。此模式原尺寸直接引用原文件，超过 4K 时额外登记原尺寸，不再生成同尺寸 JPEG。

预览与确认后，按[发布说明](../publish/README.md)选择目标。网页后台通过同一尺寸规则和浏览器 Canvas 独立编码。两个入口的文件字节、主色与摘要可能不同。
