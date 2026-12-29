# 媒体处理

[image.mjs](image.mjs) 提供静态图尺寸规划、默认作品标识生成及主色采样，供[网页后台](../../apps/server/src/app/admin/media.ts)和[图片工具](../../tools/image/README.md)共用。共享模块不访问磁盘或网络，不依赖浏览器 DOM 和本机编解码器。

浏览器用 Canvas 生成静态分发文件。离线工具使用 FFmpeg 处理图片，再由[发布工具](../../tools/publish/README.md)通过 ffprobe 校验并生成登记数据。视频自动转码仍在[待办](../../docs/开发计划/README.md)中。
