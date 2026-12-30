# 云屿壁纸 · iPhone 与 iPad

一个 SwiftUI 应用同时支持 iPhone 和 iPad，最低 iOS / iPadOS 18.0，使用 Swift 6 和 Apple 系统框架。功能见[移动端产品说明](../../../docs/产品设计/iOS/README.md)，目录与调用关系见[源码地图](../../../docs/技术架构/iOS/README.md)。

## 运行

1. 用 Xcode 打开 [YunYuWallpaper.xcodeproj](../YunYuWallpaper.xcodeproj)，选择 `YunYuWallpaperMobile` scheme 及已安装的 iPhone 或 iPad 模拟器，按 ⌘R。保留完整仓库相对路径，工程直接引用[共享图库](../Shared/README.md)和站点已有的[空态背景](../../server/public/hills.jpg)。
2. 默认连接正式公开图库。手机或平板暂时没有作品时，点「浏览桌面壁纸」。右上角菜单可来回切换。点作品查看详情、收藏或保存。首次保存时由系统询问是否允许添加照片。
3. 移动端 Target 未预设 Team。真机调试时，在 Signing & Capabilities 中选择有权使用 `com.biliww.yunyuwallpaper` 的 Team 和已配对的设备。正式分发时与 Mac 端使用同一个开发者团队和[商店记录](../README.md)。版本见[移动端配置](App/Version.xcconfig)。

旧测试版使用 `com.biliww.yunyuwallpaper.ios`。系统会将新标识的构建视为另一个应用，旧版的本地收藏不会自动迁移。需要查看原收藏时请保留旧版。

本地联调可在 Debug 的 Run → Arguments → Environment Variables 中设置 `YUNYU_CATALOG_URL` 为 HTTPS 根地址，模拟器也可使用 `http://127.0.0.1:16666` 连接已运行的本地服务。地址不带 API 路径。真机的回环地址指向设备自身。Release 忽略该环境变量。

## 构建与测试

在 `apps/apple/` 执行。可替换为本机可用的模拟器名称和版本。普通测试使用模拟响应、临时缓存和内存数据库，覆盖目标选择、分页、收藏和成品校验。

```sh
xcodebuild -project YunYuWallpaper.xcodeproj -scheme YunYuWallpaperMobile -showdestinations
xcodebuild -project YunYuWallpaper.xcodeproj -scheme YunYuWallpaperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.4' test
xcodebuild -project YunYuWallpaper.xcodeproj -scheme YunYuWallpaperMobile \
  -destination 'generic/platform=iOS' -configuration Release CODE_SIGNING_ALLOWED=NO build
```

`GalleryLive` 为独立联网检查。仅在名称以 `YunYu-Check-` 开头的专用空白模拟器运行，会请求公开图库，若本机无图则点击桌面入口，添加一张测试照片、打开分享面板并增删本地收藏。需要至少一个可保存的作品。在 Xcode 选这个 scheme 和专用模拟器按 ⌘U，或在上面的测试命令中改用该 scheme 和设备。测试报告附有截图。请勿使用日常设备或个人照片库。

工程文件已纳入源码管理，直接用 Xcode 构建即可。变更文件清单、target 或 scheme 时维护 [project.yml](../project.yml)，在 `apps/apple/` 用 XcodeGen 执行 `xcodegen generate` 后复查两个应用和联网测试的 scheme。共享源码变更后也要执行 [macOS 构建与图库检查](../AGENTS.md)。[验证记录](../../../docs/知识库/跨端/2026-12-30_Apple客户端共享图库与移动端验证.md)区分模拟器、真机与正式素材覆盖范围。
