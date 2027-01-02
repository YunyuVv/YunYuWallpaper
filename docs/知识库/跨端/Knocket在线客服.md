# Knocket 在线客服

## 启用与停用

从 [Knocket 安装页](https://console.trtc.io/knocket-installation)的「安装 / Installation」选择「网页端聊天组件 / Web Widget」。只使用公开的脚本地址，勿写入登录凭据或模型密钥。参见[官方安装教程](https://knocket.trtc.io/zh/tutorials/web-widget/)。

- [云屿管理后台](http://127.0.0.1:16666/admin)的「系统设置 → 在线客服」分别管理「网站」与「macOS 客户端」。首次部署前按[数据库说明](../../../apps/server/db/README.md)备份并补齐至 0006。新库均开启，已有库保留原值。快捷开关与[系统配置](系统配置.md)共用一条记录，按服务环境分开。
- 网站与 Mac 分别从 `GET /api/v1/config?platform=web` 和 `GET /api/v1/config?platform=macos` 读取 `customer_support.enabled`。旧接口 `GET /api/v1/support` 仍返回两个布尔值。首次请求失败时隐藏入口。管理页的[写接口](../../../apps/server/src/app/admin/api/support/route.ts)要求同源管理员会话，单次只允许改一个平台。开关不修改组件地址或已有的聊天记录。
- 网站和 Mac 共用 [knocket.json](../../../apps/server/public/support/knocket.json) 的公开 `scriptURL`。更换组件时完整保留参数，分别重新构建两端。Mac 校验 `identifier`、可选的 `type`、`autoShow` 和数字版本 `v`，拒绝重复或额外参数。

[Knocket 网页组件](https://console.trtc.io/knocket-web-widget)管理两端共用的品牌和欢迎语。当前用[云屿图标](../../../apps/server/public/yunyu-128.png)、网站蓝色 `#1269C6`、简体中文备用语言和「云屿壁纸助手」。[收件箱](https://console.trtc.io/knocket-inbox)用于处理对话。AI 接待、知识库、在线时间和通知由控制台管理，应用不持有模型凭据。

## 模块边界

- [网站根布局](../../../apps/server/src/app/layout.tsx)在[开关](../../../apps/server/src/lib/support-client.ts)允许后用 `next/script` 的 `afterInteractive` 策略和 `async` 加载 SDK。访客和管理页面均在当前文档内运行第三方脚本。站内导航复用同一实例，切回标签页或在当前页保存网站设置时刷新。已加载的页面调用官方 `hide()` 或 `show()`，关闭后的新页面不加载 SDK。
- Mac 的[独立页面](../../../apps/server/public/support/chat.html)校验公开脚本地址，只加载 `https://trtc.io/knocket-sdk/sdk.js`。按[官方 JavaScript API](https://knocket.trtc.io/zh/tutorials/widget-sdk-api/)先注册就绪回调，再加载脚本。就绪后隐藏默认悬浮入口并打开对话。收起组件后可继续对话。加载失败、接口缺失或 30 秒未就绪时提供重试。
- 集成该功能的 macOS 客户端读取当前图库服务的开关，回到前台或换源后刷新，在前台每 60 秒复查。关闭开关会隐藏「更多」和「帮助」中的入口，已打开的会话可以继续。SwiftUI 单实例窗口在 WebKit 中加载随包文档，模拟来源 `support.yunyu.invalid` 无需 DNS。关闭窗口时释放页面。直接访问网站上的静态 HTML 不会加载聊天脚本。
- 两端都不调用 `identify`，不主动传入账户、作品、搜索词或本地素材信息。访客主动填写的内容和聊天消息由 Knocket 处理。SDK 可使用浏览器或 WebKit 自己的站点存储，两端不共享访客会话。

## 验证

从仓库根目录运行 `pnpm dev:server`，打开[下载页](http://localhost:16666/download)，点击右下角客服按钮，确认出现欢迎面板和「开始聊天」。切到收藏页并单独打开后台，检查每页只有一个 SDK 脚本和一个入口。

切换开关后可读取[本地状态](http://127.0.0.1:16666/api/v1/support)。Mac Debug 的图库服务地址需指向同一个环境，例如 `http://127.0.0.1:16666`。运行 `node --test apps/server/tests/customer-support.test.mjs`，用[离线测试](../../../apps/server/tests/customer-support.test.mjs)检查双端独立开关、过期请求、组件显隐和宿主页面加载失败处理。
