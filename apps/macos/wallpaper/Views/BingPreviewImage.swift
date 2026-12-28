import SwiftUI

/// 首次显示复用窗口测量时得到的图片，仅在用户切换画质时请求另一版本。
struct BingPreviewImage: View {
    let store: BingWallpaperStore
    let item: BingWallpaperItem
    let initialImage: NSImage?
    let initialPreferUHD: Bool
    @State private var alternateImage: NSImage?

    var body: some View {
        let preferUHD = store.preferUHD
        let image = preferUHD == initialPreferUHD ? initialImage : alternateImage ?? initialImage
        ZStack {
            Rectangle().fill(.black.opacity(0.06))
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Label("无法预览", systemImage: "photo").foregroundStyle(.secondary)
            }
        }
        .clipShape(.rect(cornerRadius: 12))
        .task(id: preferUHD) {
            guard preferUHD != initialPreferUHD, alternateImage == nil else { return }
            let replacement = await store.service.previewImage(for: item, preferUHD: preferUHD)
            guard !Task.isCancelled else { return }
            alternateImage = replacement
        }
    }
}
