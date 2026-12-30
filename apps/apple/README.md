# 云屿壁纸 · Apple 工程

用 Xcode 打开 [YunYuWallpaper.xcodeproj](YunYuWallpaper.xcodeproj)。两个原生应用分别构建、签名和发布。直接运行已生成的工程即可，无需安装 Node.js 或 XcodeGen。

| 应用 Scheme | 目标设备 | Swift 模块 | 入口与版本 |
| --- | --- | --- | --- |
| `YunYuWallpaperMac` | My Mac，macOS 26.2 及以上 | `wallpaper` | [桌面端](macOS/README.md) · [应用入口](macOS/App/wallpaperApp.swift) · [版本配置](macOS/App/Version.xcconfig) |
| `YunYuWallpaperMobile` | iPhone、iPad，iOS / iPadOS 18.0 及以上 | `YunYuWallpaper` | [移动端](iOS/README.md) · [应用入口](iOS/App/Library.swift) · [版本配置](iOS/App/Version.xcconfig) |

两个应用在 Debug 和 Release 下共用 `com.biliww.yunyuwallpaper`。[project.yml](project.yml) 通过 `appBundleID` 统一维护这个标识，两个测试 Target 的标识独立。准备[通用购买](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-platforms/)时，在同一个 App Store Connect 记录中添加 iOS 和 macOS 平台，分别上传各自的构建版本。仅发布 Mac 版不会显示 iPhone 和 iPad 支持。

## 代码归属

- [Shared](Shared/README.md) 的模型、网络、缓存、图库状态、收藏环境值和 AppIcon 由两个应用直接编译。两端保留独立的模块名和数据目录，收藏不会自动跨设备同步。
- [macOS](macOS/) 独立管理桌面、窗口、菜单栏、本地素材与设置。菜单栏图标、主题色和本地化显示名仅打包到 Mac。
- [iOS](iOS/) 负责设备规格、界面、相册和文件分享。空态直接引用[现有背景](../server/public/hills.jpg)，请保留仓库相对路径。
- [Tests/macOS](Tests/macOS/) 配合 [scripts](scripts/) 独立编译，避免启动正式应用。[Tests/iOS](Tests/iOS/) 和 [Tests/iOSFlow](Tests/iOSFlow/) 分别属于单元测试和界面测试 Target。`GalleryLive` 是移动端独立联网测试 Scheme，使用条件见[移动端验证说明](iOS/README.md#构建与测试)。

## 构建和检查

以下命令从 `apps/apple/` 执行。模拟器设备名和运行时按本机安装情况替换。

```sh
xcodebuild -list -project YunYuWallpaper.xcodeproj
xcodebuild -project YunYuWallpaper.xcodeproj -scheme YunYuWallpaperMac \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath /tmp/wallpaper-build-check CODE_SIGNING_ALLOWED=NO build
bash scripts/check-updates.sh
bash scripts/check-wallpaper-gallery.sh
xcodebuild -project YunYuWallpaper.xcodeproj -scheme YunYuWallpaperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro,OS=18.4' test
```

## 工程维护

[project.yml](project.yml) 是工程结构和构建设置的来源。新增、移动文件或调整 Target 后，使用 XcodeGen 2.46.0 在此目录执行 `xcodegen generate`，同时维护生成的工程和共享 Scheme。只修改已有 Swift 文件或对应平台的 Version.xcconfig 无需重新生成。版本号由各自的 xcconfig 提供，避免在工程编辑器中添加同名覆盖项。

修改共享代码时验证两个应用。更多命令见[开发指南](AGENTS.md)，Mac 自动打包条件见[安装与发布](../../deploy/macos/README.md)。
