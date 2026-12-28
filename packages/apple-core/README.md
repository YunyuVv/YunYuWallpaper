# Apple 共享模块

当 iOS 开始复用 macOS 的 API 模型、下载或缓存逻辑时，在这里建立 Swift Package，并为两个平台分别构建。共享层不引入 AppKit，也不依赖 macOS 的 SwiftData 存储位置。现有实现保留在 [macOS 工程](../../apps/macos/)。
