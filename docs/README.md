# 云屿壁纸文档

macOS 客户端已有本地壁纸和在线素材浏览功能。Next.js 图库服务提供网页后台、发布与查询接口。macOS 的「发现」展示每日精选、本地壁纸和最近使用，空库可离线预览内置图，Debug 和 Release 都可从顶部导航打开[云屿图库](../apps/apple/macOS/README.md)。[iPhone 与 iPad](../apps/apple/iOS/README.md)可浏览、预览、收藏与保存在线壁纸。[Windows](../apps/windows/README.md)支持图库、静态和视频壁纸。Android 处于规划阶段。

## 接手开发

先读[通用开发规范](../AGENTS.md)和[技术栈、目录与系统关系](技术架构/README.md)，Apple 两端从[统一工程](../apps/apple/README.md)启动。按模块进入 [macOS 源码地图](技术架构/macOS/README.md)、[iOS 源码地图](技术架构/iOS/README.md)或[服务端源码地图](技术架构/服务端/README.md)。结合[开发计划](开发计划/README.md)和[知识库](知识库/README.md)确认已验证的范围，再核对当前分支、工作区与源码。

## 按任务查找

| 想做什么 | 从这里开始 |
| --- | --- |
| 了解各端功能和交互 | [产品设计](产品设计/README.md) · [macOS 浏览与设置壁纸](产品设计/macOS/README.md) |
| 查找代码或定位数据流 | [技术架构](技术架构/README.md) · [macOS 源码地图](技术架构/macOS/README.md) · [iOS 源码地图](技术架构/iOS/README.md) · [后台与图库读写流程](技术架构/服务端/README.md) |
| 用 Agent 查询、上传、整理或发布图库 | [yunyu-wallpaper-admin](../.agents/skills/yunyu-wallpaper-admin/SKILL.md) · [管理命令、鉴权与验收](API接口/Agent后台管理.md) |
| 接入列表、详情或发布接口 | [API 接口](API接口/README.md) · [OpenAPI 契约](../packages/api-contracts/openapi.yaml) · [本机在线文档](http://localhost:16666/admin/api-docs) |
| 开发访客网站 | [网站功能](产品设计/README.md#访客网站) · [前台源码与下载流程](技术架构/服务端/README.md#访客网站) |
| 制作和发布壁纸 | [管理后台](产品设计/管理后台/README.md) · [生产流程与选型](知识库/壁纸生产/壁纸生产流程与模型选择.md) · [发布工具](../tools/publish/README.md) |
| 安装应用或配置服务 | [macOS 安装与更新](../deploy/macos/README.md) · [部署运维](../deploy/README.md) |
| 排查故障或查验证记录 | [知识库](知识库/README.md) |
| 查阅计划和早期方案 | [开发计划](开发计划/README.md) · [历史归档](历史归档/README.md) |

## 开发入口

[仓库首页](../README.md) · [通用开发规范](../AGENTS.md) · [macOS 开发规范](../apps/apple/AGENTS.md) · [启动本地服务](../apps/server/README.md)

文档中的命令默认从仓库根目录执行。子项目指南如标注了工作目录，以该指南为准。历史记录中的验证结果只覆盖当时列出的环境和版本。
