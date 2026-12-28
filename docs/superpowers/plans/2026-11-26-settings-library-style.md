# 设置与我的壁纸轻量原生风格实施计划

**目标：** 设置内容采用普通系统分组；我的壁纸采用图片画廊，保留现有选择、批量、详情和应用行为。视频缩略图使用静态封面，只有进入预览才播放。

**实现：** 共享设置分组/行组件；异步缩略图服务接收 URL、书签、类型和目标像素等值快照，在独立 actor 生成保持比例的图片或视频封面。缓存限制数量与字节，合并同源请求，界面任务可取消。

## 范围

- 保留 Swift 6/MainActor 和 SwiftData 当前模型，不改用户偏好键、数据库或壁纸应用流程。
- 设置保留开机自启、Dock/菜单栏约束、主题、视频省电、监控、更新和关于；低频更新地址折叠展示。
- 设置/季节页面共用轻背景组件；侧栏、工具栏、其他页面的玻璃样式保留。
- 我的壁纸缩略图固定 16:10，保持图片比例；小圆角、单一主题色选中框、使用中小角标，悬停或键盘聚焦时可查看名称和操作。
- 图像缩采样和视频取帧后保留静态结果，浏览网格/列表不创建 AVPlayer。
- 新增类型和方法使用中文注释；保留工作区已有修改，不提交、不发布，不在测试时更换真实壁纸。

## 步骤

- [x] 增加 `Views/SettingsComponents.swift`，共享标题分组、背景和设置行；设置与季节页使用同一风格。
- [x] 重组 `SettingsView.swift` 内容，保留动作及偏好约束，移除玻璃嵌套、冗余说明和大渐变诊断按钮。
- [x] 增加 `Models/MediaThumbnailRequest.swift` 与 `Services/MediaThumbnailService.swift`，支持原比例图片缩采样、视频一次取帧、访问书签、并发请求合并、取消、失败和有界缓存。
- [x] 增加 `Views/MediaThumbnailView.swift`，替换网格/列表的缩略图；现有详情播放器保留。
- [x] 简化 `LibraryView.swift` 背景和卡片间距；调整 `MediaComponents.swift` 图片比例、圆角、角标及单一选中框，保留快捷操作和键盘可达性。
- [x] 用生成的图片/视频检查比例、封面、缓存及取消；渲染设置和素材库明暗/宽窄预览，验证没有实际播放器缩略图。
- [x] 完整 Debug 构建、差异检查，记录知识库与验证限制；不为单纯样式添加镜像测试。

## 验证命令

`bash scripts/check-media-thumbnails.sh`：临时图片和短视频的真实缩略图检查，不读取正式素材库。

`xcodebuild -project wallpaper.xcodeproj -scheme wallpaper -configuration Debug -destination 'platform=macOS' -derivedDataPath /tmp/wallpaper-build-check CODE_SIGNING_ALLOWED=NO build`：完整编译。

原生预览使用独立偏好和内存 SwiftData 容器，禁用会操作开机自启或正式数据的入口；查看宽窄布局、普通选中/使用中和视频静态封面。

## 完成结果

完整 Debug 构建、静态缩略图检查及原生预览编译通过；已查看设置/画廊明暗和宽窄快照，以及聚焦卡片操作。验证范围、视频取帧隔离决策及缓存约定记录在 `docs/知识库/2026-11-26_设置与我的壁纸原生风格.md`。无提交、发布或正式用户数据/壁纸修改。
